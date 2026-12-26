// Package letters puts text into the running game without a key press. The game loads
// an add-on file when it is asked to, not before, so the file can be written while the
// game runs; a sound file that appears tells the add-on when. Letters.lua is the other
// half and explains the rules the game sets.
package letters

import (
	"encoding/binary"
	"encoding/hex"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
)

// Count is how many letters one run of the game can take. Letters.lua has it too.
const Count = 300

// MaxBytes is the most text put in one letter.
const MaxBytes = 4000

const proofs = 9

// Box is the game's add-on folder, seen as a letter box.
type Box struct{ AddOns string }

func (b Box) root(parts ...string) string {
	return filepath.Join(append([]string{b.AddOns, "Whisperstone"}, parts...)...)
}

func (b Box) folder(n int) string {
	return filepath.Join(b.AddOns, fmt.Sprintf("Whisperstone_L%03d", n))
}

func bell(n int) string { return fmt.Sprintf("%03d.wav", n) }

// Installed reports whether the add-on is there.
func (b Box) Installed() bool {
	_, err := os.Stat(b.root("Whisperstone.toc"))
	return err == nil
}

// Install copies the add-on in and makes the empty letters. Only with the game closed:
// it finds new files at launch.
func (b Box) Install(addon fs.FS) error {
	if _, err := os.Stat(b.AddOns); err != nil {
		return err
	}
	if err := b.Uninstall(); err != nil {
		return err
	}
	if err := os.CopyFS(b.root(), addon); err != nil {
		return err
	}
	for n := 1; n <= Count; n++ {
		if err := os.MkdirAll(b.folder(n), 0o755); err != nil {
			return err
		}
		toc := fmt.Sprintf("## Interface: 16001\n## Title: Whisperstone letter %d\n## Group: Whisperstone\n"+
			"## LoadOnDemand: 1\n## Dependencies: Whisperstone\n\nLetter.lua\n", n)
		if err := os.WriteFile(filepath.Join(b.folder(n), filepath.Base(b.folder(n))+".toc"), []byte(toc), 0o644); err != nil {
			return err
		}
		if err := os.WriteFile(b.letter(n), []byte("Whisperstone_Letter = nil\n"), 0o644); err != nil {
			return err
		}
	}
	return b.Restore()
}

func (b Box) letter(n int) string { return filepath.Join(b.folder(n), "Letter.lua") }

// Uninstall removes exactly the folders Install makes, and stage 1's.
func (b Box) Uninstall() error {
	entries, err := os.ReadDir(b.AddOns)
	if err != nil {
		return err
	}
	for _, e := range entries {
		number, ours := strings.CutPrefix(e.Name(), "Whisperstone_L")
		ours = ours && len(number) >= 2 && strings.Trim(number, "0123456789") == ""
		if e.IsDir() && (ours || e.Name() == "Whisperstone") {
			if err := os.RemoveAll(filepath.Join(b.AddOns, e.Name())); err != nil {
				return err
			}
		}
	}
	return nil
}

// silence is a hundredth of a second of 8-bit nothing.
func silence() []byte {
	wav := make([]byte, 124)
	copy(wav, "RIFF")
	binary.LittleEndian.PutUint32(wav[4:], 116)
	copy(wav[8:], "WAVEfmt ")
	binary.LittleEndian.PutUint32(wav[16:], 16)
	binary.LittleEndian.PutUint16(wav[20:], 1)
	binary.LittleEndian.PutUint16(wav[22:], 1)
	binary.LittleEndian.PutUint32(wav[24:], 8000)
	binary.LittleEndian.PutUint32(wav[28:], 8000)
	binary.LittleEndian.PutUint16(wav[32:], 1)
	binary.LittleEndian.PutUint16(wav[34:], 8)
	copy(wav[36:], "data")
	binary.LittleEndian.PutUint32(wav[40:], 80)
	for i := 44; i < len(wav); i++ {
		wav[i] = 128
	}
	return wav
}

// Restore puts every bell on disk, as the game must find them when it starts.
func (b Box) Restore() error {
	for _, kind := range []string{"bells", "ctl"} {
		if err := errors.Join(os.RemoveAll(b.root(kind+".parked")), os.RemoveAll(b.root(kind)),
			os.MkdirAll(b.root(kind), 0o755)); err != nil {
			return err
		}
	}
	names := []string{filepath.Join("ctl", "on.wav")}
	for i := 1; i <= proofs; i++ {
		names = append(names, filepath.Join("ctl", fmt.Sprintf("off%d.wav", i)))
	}
	for n := 1; n <= Count; n++ {
		names = append(names, filepath.Join("bells", bell(n)))
	}
	for _, name := range names {
		if err := os.WriteFile(b.root(name), silence(), 0o644); err != nil {
			return err
		}
	}
	return nil
}

// Parked reports whether the bells are away.
func (b Box) Parked() bool {
	_, err := os.Stat(b.root("bells.parked"))
	return err == nil
}

// Park takes every bell away, then puts one back to prove that bells can ring. Only
// once the game has started and listed its files.
func (b Box) Park() error {
	for _, kind := range []string{"bells", "ctl"} {
		if err := errors.Join(os.Rename(b.root(kind), b.root(kind+".parked")), os.Mkdir(b.root(kind), 0o755)); err != nil {
			return err
		}
	}
	return os.WriteFile(b.root("ctl", "on.wav"), silence(), 0o644)
}

// Post writes letter n and rings its bell.
func (b Box) Post(n int, token, text string) error {
	if n < 1 || n > Count {
		return fmt.Errorf("no letter %d", n)
	}
	lua := fmt.Sprintf("Whisperstone_Letter = { token = \"%s\", n = %d, hex = \"%s\" }\n", token, n, hex.EncodeToString([]byte(text)))
	// Swapped in whole, so the game can't read half a letter.
	if err := os.WriteFile(b.letter(n)+".new", []byte(lua), 0o644); err != nil {
		return err
	}
	if err := os.Rename(b.letter(n)+".new", b.letter(n)); err != nil {
		return err
	}
	return os.Rename(b.root("bells.parked", bell(n)), b.root("bells", bell(n)))
}

// Burn empties letter n once it is read: it held chat.
func (b Box) Burn(n int) error {
	return os.WriteFile(b.letter(n), []byte("Whisperstone_Letter = nil\n"), 0o644)
}
