// Package strip reads the coloured blocks that addon/Whisperstone/Strip.lua paints
// in the top left corner of the game. The encoding is described in Codec.lua.
package strip

import (
	"errors"
	"strconv"
	"strings"
)

const (
	perRow, rows = 200, 12
	largest      = 4 // pixels per block; /ws size

	// Width and Height are the most that is ever painted, in pixels of the game's own window.
	Width  = largest * perRow
	Height = largest * rows
)

// ErrNone means there is no strip in the picture at all.
var ErrNone = errors.New("no strip")

// ErrDamaged means there is one, but it did not come through whole.
var ErrDamaged = errors.New("damaged strip")

// Decode reads the payload, whatever size the blocks are. pixel returns the colour at a
// position.
func Decode(pixel func(x, y int) (r, g, b byte)) (string, error) {
	for _, cell := range []int{2, 1, largest} {
		if payload, err := decode(pixel, cell); err != ErrNone {
			return payload, err
		}
	}
	return "", ErrNone
}

func decode(pixel func(x, y int) (r, g, b byte), cell int) (string, error) {
	var out []byte
	need, held, bits := 6, 0, 0
	for i := 0; i < perRow*rows && len(out) < need; i++ {
		r, g, b := pixel(i%perRow*cell+cell/2, i/perRow*cell+cell/2)
		held <<= 3
		if r >= 128 {
			held |= 4
		}
		if g >= 128 {
			held |= 2
		}
		if b >= 128 {
			held |= 1
		}
		if bits += 3; bits < 8 {
			continue
		}
		bits -= 8
		out = append(out, byte(held>>bits))
		held &= 1<<bits - 1
		switch len(out) {
		case 2:
			if out[0] != 0xC7 || out[1] != 0x1A {
				return "", ErrNone
			}
		case 6:
			if need = 8 + int(out[4])<<8 + int(out[5]); need > perRow*rows*3/8 {
				return "", ErrDamaged
			}
		}
	}
	if len(out) < need {
		return "", ErrDamaged
	}
	s1, s2 := 0, 0
	for _, c := range out[2 : need-2] {
		s1 = (s1 + int(c)) % 255
		s2 = (s2 + s1) % 255
	}
	if int(out[need-2]) != s1 || int(out[need-1]) != s2 {
		return "", ErrDamaged
	}
	return string(out[6 : need-2]), nil
}

// Record is one numbered line from the add-on.
type Record struct {
	Seq  int
	Kind string
	Rest string // the other fields, still joined by |
}

// Frame is everything one look at the strip says.
type Frame struct {
	Token, Boot string // together they name one connection of the add-on
	Next        int    // the letter the add-on is waiting for
	Combat      bool
	Locked      bool // the game has locked chat for add-ons
	Records     []Record
}

// Parse reads a decoded payload.
func Parse(payload string) (Frame, error) {
	lines := strings.Split(payload, "\n")
	head := strings.Split(lines[0], "|")
	if len(head) != 6 || head[0] != "W2" {
		return Frame{}, ErrDamaged
	}
	next, err := strconv.Atoi(head[4])
	if err != nil {
		return Frame{}, ErrDamaged
	}
	f := Frame{Token: head[1], Boot: head[2], Next: next,
		Combat: strings.Contains(head[5], "C"), Locked: strings.Contains(head[5], "L")}
	for _, line := range lines[1:] {
		p := strings.SplitN(line, "|", 3)
		seq, err := strconv.Atoi(p[0])
		if err != nil || len(p) != 3 {
			return Frame{}, ErrDamaged
		}
		f.Records = append(f.Records, Record{Seq: seq, Kind: p[1], Rest: p[2]})
	}
	return f, nil
}
