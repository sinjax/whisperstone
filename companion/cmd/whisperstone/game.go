//go:build windows

package main

import (
	"bytes"
	"errors"
	"fmt"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"unsafe"

	"golang.org/x/sys/windows"

	"github.com/stevenpetroff/steamdeckforever/companion/internal/strip"
)

var (
	user32 = windows.NewLazySystemDLL("user32.dll")
	gdi32  = windows.NewLazySystemDLL("gdi32.dll")

	clientToScreen     = user32.NewProc("ClientToScreen")
	isIconic           = user32.NewProc("IsIconic")
	isWindowVisible    = user32.NewProc("IsWindowVisible")
	getDC              = user32.NewProc("GetDC")
	releaseDC          = user32.NewProc("ReleaseDC")
	setDPIAware        = user32.NewProc("SetProcessDPIAware")
	createCompatibleDC = gdi32.NewProc("CreateCompatibleDC")
	createDIBSection   = gdi32.NewProc("CreateDIBSection")
	selectObject       = gdi32.NewProc("SelectObject")
	bitBlt             = gdi32.NewProc("BitBlt")
	gdiFlush           = gdi32.NewProc("GdiFlush")
)

var errNoWindow = errors.New("the game has no window to read")

// screen is the real game: its process, and one corner of its window.
type screen struct {
	pid     uint32
	session string
	window  windows.HWND
	memory  uintptr // a device context with the bitmap selected
	bits    unsafe.Pointer
}

// Session is the process and when it started, so a reused number is not mistaken for it.
func (s *screen) Session() string {
	if s.pid != 0 && s.session == session(s.pid) {
		return s.session
	}
	s.pid, s.session, s.window = 0, "", 0
	snap, err := windows.CreateToolhelp32Snapshot(windows.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return ""
	}
	defer windows.CloseHandle(snap)
	e := windows.ProcessEntry32{Size: uint32(unsafe.Sizeof(windows.ProcessEntry32{}))}
	for err = windows.Process32First(snap, &e); err == nil; err = windows.Process32Next(snap, &e) {
		if strings.EqualFold(windows.UTF16ToString(e.ExeFile[:]), "Wow.exe") {
			if id := session(e.ProcessID); id != "" {
				s.pid, s.session = e.ProcessID, id
				return id
			}
		}
	}
	return ""
}

// session is "" unless pid is WoW Forever: retail's program is called Wow.exe too.
func session(pid uint32) string {
	h, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION|windows.SYNCHRONIZE, false, pid)
	if err != nil {
		return ""
	}
	defer windows.CloseHandle(h)
	if done, err := windows.WaitForSingleObject(h, 0); err != nil || done == windows.WAIT_OBJECT_0 {
		return ""
	}
	name := make([]uint16, 1024)
	size := uint32(len(name))
	if windows.QueryFullProcessImageName(h, 0, &name[0], &size) != nil {
		return ""
	}
	path := windows.UTF16ToString(name[:size])
	if !strings.EqualFold(filepath.Base(filepath.Dir(path)), "_forever_") || !strings.EqualFold(filepath.Base(path), "Wow.exe") {
		return ""
	}
	var made, x, y, z windows.Filetime
	if windows.GetProcessTimes(h, &made, &x, &y, &z) != nil {
		return ""
	}
	return fmt.Sprintf("%d:%d", pid, made.Nanoseconds())
}

var foundWindow windows.HWND
var wantedPID uint32
var findWindow = windows.NewCallback(func(h windows.HWND, _ uintptr) uintptr {
	var pid uint32
	windows.GetWindowThreadProcessId(h, &pid)
	if visible, _, _ := isWindowVisible.Call(uintptr(h)); pid == wantedPID && visible != 0 {
		foundWindow = h
		return 0
	}
	return 1
})

// Payload captures only the corner with the strip in it. One goroutine only.
func (s *screen) Payload() (string, error) {
	if s.window == 0 || !windows.IsWindow(s.window) {
		foundWindow, wantedPID = 0, s.pid
		_ = windows.EnumWindows(findWindow, nil) // stopping early counts as an error
		if s.window = foundWindow; s.window == 0 {
			return "", errNoWindow
		}
	}
	var at struct{ X, Y int32 }
	if small, _, _ := isIconic.Call(uintptr(s.window)); small != 0 {
		return "", errNoWindow
	}
	if ok, _, _ := clientToScreen.Call(uintptr(s.window), uintptr(unsafe.Pointer(&at))); ok == 0 {
		return "", errNoWindow
	}
	if s.memory == 0 {
		if err := s.prepare(); err != nil {
			return "", err
		}
	}
	dc, _, _ := getDC.Call(0)
	if dc == 0 {
		return "", errNoWindow
	}
	defer releaseDC.Call(0, dc)
	const copyPixels = 0x00CC0020 // SRCCOPY
	if ok, _, err := bitBlt.Call(s.memory, 0, 0, strip.Width, strip.Height, dc, uintptr(at.X), uintptr(at.Y), copyPixels); ok == 0 {
		return "", err
	}
	gdiFlush.Call()
	px := unsafe.Slice((*[4]byte)(s.bits), strip.Width*strip.Height) // B, G, R, unused
	return strip.Decode(func(x, y int) (byte, byte, byte) {
		p := px[y*strip.Width+x]
		return p[2], p[1], p[0]
	})
}

func (s *screen) prepare() error {
	setDPIAware.Call()
	dc, _, err := createCompatibleDC.Call(0)
	if dc == 0 {
		return err
	}
	header := struct {
		Size          uint32
		Width, Height int32
		Planes, Bits  uint16
		Rest          [6]uint32
	}{Size: 40, Width: strip.Width, Height: -strip.Height, Planes: 1, Bits: 32} // minus: top row first
	bitmap, _, err := createDIBSection.Call(dc, uintptr(unsafe.Pointer(&header)), 0, uintptr(unsafe.Pointer(&s.bits)), 0, 0)
	if bitmap == 0 {
		return err
	}
	selectObject.Call(dc, bitmap)
	s.memory = dc
	return nil
}

// pretend is the tests' game: test/whisperstone runs the real add-on and paints a file.
type pretend struct{ dir string }

func (p *pretend) Session() string {
	b, _ := os.ReadFile(filepath.Join(p.dir, "game.txt"))
	return strings.TrimSpace(string(b))
}

func (p *pretend) Payload() (string, error) {
	b, err := os.ReadFile(filepath.Join(p.dir, "frame.png"))
	if err != nil {
		return "", err
	}
	img, err := png.Decode(bytes.NewReader(b))
	if err != nil {
		return "", err
	}
	return strip.Decode(func(x, y int) (byte, byte, byte) {
		r, g, b, _ := img.At(x, y).RGBA()
		return byte(r >> 8), byte(g >> 8), byte(b >> 8)
	})
}
