// Package bridge joins the game to the phone page: it turns what the add-on paints into
// chat messages, and what the phone writes into letters, and follows each message until
// the game shows it or says why not. It never logs chat or names.
package bridge

import (
	"context"
	"log/slog"
	"strings"
	"sync"
	"time"

	"github.com/stevenpetroff/steamdeckforever/companion/internal/letters"
	"github.com/stevenpetroff/steamdeckforever/companion/internal/protocol"
	"github.com/stevenpetroff/steamdeckforever/companion/internal/strip"
)

const (
	look       = 50 * time.Millisecond
	lookNoGame = 500 * time.Millisecond
	// lostAfter is how long the strip may be unreadable (a loading screen, the game
	// minimised) before the phone is told the game can't be seen.
	lostAfter = 5 * time.Second
	// readWithin is how long the game gets to pick up a letter. Loading screens count.
	readWithin = 20 * time.Second
	// answerWithin covers the add-on's own minute of waiting for a button press.
	answerWithin = 80 * time.Second
	keepResults  = 200
)

// Game is the running game, as far as the bridge can see it.
type Game interface {
	// Session names this run of the game, or "" when it isn't running.
	Session() string
	// Payload is the strip's text right now.
	Payload() (string, error)
}

// Options configures a Bridge.
type Options struct {
	Game    Game
	Box     letters.Box
	Publish func(protocol.Message)
	Log     *slog.Logger
	// Armed is the run of the game whose bells were parked, kept across restarts of
	// this program, and SetArmed stores it.
	Armed    string
	SetArmed func(string)
}

type action struct {
	id, kind, line string
	state          protocol.SendResult
	final          bool
	started        time.Time
	letter         int           // 0 until written
	changed        chan struct{} // closed and replaced at every change of state
}

// Bridge implements server.Actor and server.StatusSource.
type Bridge struct {
	opts Options

	mu      sync.Mutex
	status  protocol.Status
	actions map[string]*action
	order   []string  // ids, oldest first, to forget old results
	queue   []*action // not yet in a letter

	// Only Run's goroutine touches these.
	conn    string // token and boot of the add-on's connection
	lastSeq int
	deaf    bool // bells don't work in this run of the game
	open    int  // the letter the game has not read yet, 0 if none

	seenAt time.Time
}

// New returns a bridge. Run makes it work.
func New(o Options) *Bridge {
	if o.Log == nil {
		o.Log = slog.New(slog.DiscardHandler)
	}
	return &Bridge{opts: o, actions: map[string]*action{}, status: protocol.Status{Game: protocol.GameOff}}
}

// Status is what the phone's status line shows.
func (b *Bridge) Status() protocol.Status {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.status
}

// Act sends one message and calls update for every change, the last one final. A
// repeated id follows the first attempt, so nothing is ever said twice.
func (b *Bridge) Act(ctx context.Context, id string, act protocol.Action, update func(protocol.SendResult)) {
	b.mu.Lock()
	a := b.actions[id]
	if a == nil {
		a = &action{id: id, started: time.Now(), changed: make(chan struct{})}
		b.actions[id] = a
		b.order = append(b.order, id)
		if len(b.order) > keepResults {
			delete(b.actions, b.order[0])
			b.order = b.order[1:]
		}
		if act.Late {
			a.state, a.final = notSent(protocol.ReasonStale), true
		} else if reason := check(act); reason != "" {
			a.state, a.final = notSent(reason), true
		} else if b.status.Game != protocol.GameReady {
			a.state, a.final = notSent(protocol.ReasonNoGame), true
		} else {
			a.kind, a.line = act.Kind, strings.Join([]string{id, act.Kind, act.To, act.Text}, "\t")
			b.queue = append(b.queue, a)
		}
	}
	b.mu.Unlock()
	var last protocol.SendResult
	for {
		b.mu.Lock()
		state, final, changed := a.state, a.final, a.changed
		b.mu.Unlock()
		if state != last {
			last = state
			update(state)
		}
		if final {
			return
		}
		select {
		case <-changed:
		case <-ctx.Done():
			return
		}
	}
}

func notSent(r protocol.Reason) protocol.SendResult {
	return protocol.SendResult{Outcome: protocol.OutcomeNotSent, Reason: r}
}

// kinds says which actions take a target.
var kinds = map[string]bool{"SAY": false, "YELL": false, "PARTY": false, "RAID": false, "GUILD": false,
	"EMOTE": false, "WHISPER": true, "CHANNEL": true, "CANCEL": true}

func check(a protocol.Action) protocol.Reason {
	needsTo, ok := kinds[a.Kind]
	switch {
	case !ok || needsTo != (a.To != "") || strings.ContainsAny(a.To+a.Text, "\t\r\n\x00"):
		return protocol.ReasonInvalidText
	case a.Kind != "CANCEL" && strings.TrimSpace(a.Text) == "":
		return protocol.ReasonInvalidText
	case a.Kind == "EMOTE" && strings.Trim(a.Text, "ABCDEFGHIJKLMNOPQRSTUVWXYZ") != "":
		return protocol.ReasonInvalidText
	case a.Kind == "CHANNEL" && (len(a.To) != 1 || a.To[0] < '1' || a.To[0] > '9'):
		return protocol.ReasonInvalidText
	case strings.HasPrefix(a.Text, "/"): // would be said out loud, not obeyed
		return protocol.ReasonInvalidText
	case len(a.Text) > protocol.MaxMessageBytes || len(a.To) > 100:
		return protocol.ReasonTooLong
	}
	return ""
}

// set records a new state; b.mu is held.
func (b *Bridge) set(a *action, state protocol.SendResult, final bool) {
	if a.final {
		return
	}
	a.state, a.final = state, final
	close(a.changed)
	a.changed = make(chan struct{})
}

// states turns the add-on's words into results.
var states = map[string]struct {
	result protocol.SendResult
	final  bool
}{
	"held":      {protocol.SendResult{Outcome: protocol.OutcomeHeld}, false},
	"seen":      {protocol.SendResult{Outcome: protocol.OutcomeSent}, true},
	"unseen":    {notSent(protocol.ReasonUnseen), true},
	"locked":    {notSent(protocol.ReasonLocked), true},
	"nogroup":   {notSent(protocol.ReasonNoGroup), true},
	"noguild":   {notSent(protocol.ReasonNoGuild), true},
	"nochannel": {notSent(protocol.ReasonNoChannel), true},
	"noplayer":  {notSent(protocol.ReasonNoPlayer), true},
	"expired":   {notSent(protocol.ReasonExpired), true},
	"cancelled": {notSent(protocol.ReasonCancelled), true},
	"refused":   {notSent(protocol.ReasonRefused), true},
}

// Run looks at the game until ctx ends.
func (b *Bridge) Run(ctx context.Context) {
	session := b.opts.Game.Session()
	if session == "" {
		b.restore()
	}
	for {
		wait := look
		now := b.opts.Game.Session()
		if now == "" {
			if session != "" {
				b.opts.Log.Info("the game has closed")
				b.restore()
				b.dropAll(protocol.ReasonNoGame)
			}
			b.conn, b.open = "", 0
			b.setGame(protocol.GameOff, false)
			wait = lookNoGame
		} else {
			b.look(now)
		}
		session = now
		select {
		case <-ctx.Done():
			return
		case <-time.After(wait):
		}
	}
}

func (b *Bridge) restore() {
	if err := b.opts.Box.Restore(); err != nil {
		b.opts.Log.Error("putting the bells back", "err", err)
	}
}

func (b *Bridge) setGame(g protocol.GameState, locked bool) {
	b.mu.Lock()
	b.status = protocol.Status{Game: g, Locked: locked}
	b.mu.Unlock()
}

func (b *Bridge) look(session string) {
	b.expire()
	payload, err := b.opts.Game.Payload()
	var f strip.Frame
	if err == nil {
		f, err = strip.Parse(payload)
	}
	if err != nil {
		if time.Since(b.seenAt) > lostAfter {
			b.setGame(protocol.GameWaiting, false)
		}
		return
	}
	b.seenAt = time.Now()

	// Seeing the strip means the add-on runs, so the game listed its files long ago.
	if b.opts.Armed != session {
		b.deaf = b.opts.Box.Parked()
		if b.deaf {
			b.opts.Log.Warn("the bells were away when this game started; it can't receive until it restarts")
			b.restore()
		} else if err := b.opts.Box.Park(); err != nil {
			b.opts.Log.Error("moving the bells", "err", err)
			b.deaf = true
		}
		b.opts.Armed = session
		b.opts.SetArmed(session)
	}
	if conn := f.Boot + " " + f.Token; conn != b.conn {
		if b.conn != "" {
			b.dropAll(protocol.ReasonUnseen) // its add-on has forgotten them
		}
		b.conn, b.lastSeq, b.open = conn, 0, 0
	}
	for _, r := range f.Records {
		if r.Seq <= b.lastSeq {
			continue
		}
		if b.lastSeq > 0 && r.Seq > b.lastSeq+1 {
			b.opts.Log.Warn("missed records", "count", r.Seq-b.lastSeq-1)
		}
		b.lastSeq = r.Seq
		b.record(r)
	}
	switch {
	case b.deaf:
		b.setGame(protocol.GameDeaf, f.Locked)
	case f.Next > letters.Count:
		b.setGame(protocol.GameFull, f.Locked)
	default:
		b.setGame(protocol.GameReady, f.Locked)
	}
	b.post(f)
}

func (b *Bridge) record(r strip.Record) {
	switch r.Kind {
	case "M":
		p := strings.SplitN(r.Rest, "|", 4)
		if len(p) != 4 {
			return
		}
		channel, name, _ := strings.Cut(p[0], ":")
		b.opts.Publish(protocol.Message{Time: time.Now().Format("01/02 15:04:05.000"),
			Channel: protocol.Channel(channel), ChannelName: name, Outgoing: p[1] == "1", Sender: p[2], Text: p[3]})
	case "R":
		id, word, _ := strings.Cut(r.Rest, "|")
		b.mu.Lock()
		defer b.mu.Unlock()
		if a, s := b.actions[id], states[word]; a != nil && s.result.Outcome != "" {
			b.set(a, s.result, s.final)
		}
	case "S":
		b.deaf = !strings.HasPrefix(r.Rest, "bells")
		b.opts.Log.Info("the add-on connected", "receives", !b.deaf)
	case "X":
		b.opts.Log.Warn("the game could not read a letter", "why", r.Rest)
		b.mu.Lock()
		defer b.mu.Unlock()
		for _, a := range b.actions {
			if a.letter != 0 && a.letter == b.open && a.state.Outcome == "" {
				b.set(a, notSent(protocol.ReasonRefused), true)
			}
		}
	}
}

// post writes everything waiting into the next letter, once the last one was read.
func (b *Bridge) post(f strip.Frame) {
	if b.open != 0 {
		if f.Next <= b.open {
			return
		}
		if err := b.opts.Box.Burn(b.open); err != nil {
			b.opts.Log.Warn("emptying a letter", "err", err)
		}
		b.mu.Lock()
		for _, a := range b.actions { // the add-on answers for the message, not for this
			if a.letter == b.open && a.kind == "CANCEL" {
				b.set(a, protocol.SendResult{Outcome: protocol.OutcomeSent}, true)
			}
		}
		b.mu.Unlock()
		b.open = 0
	}
	if b.deaf || f.Next > letters.Count {
		return
	}
	b.mu.Lock()
	defer b.mu.Unlock()
	var text strings.Builder
	n := 0
	for ; n < len(b.queue) && text.Len()+len(b.queue[n].line)+1 <= letters.MaxBytes; n++ {
		text.WriteString(b.queue[n].line + "\n")
	}
	if n == 0 {
		return
	}
	batch := b.queue[:n:n]
	b.queue = b.queue[n:]
	if err := b.opts.Box.Post(f.Next, f.Token, text.String()); err != nil {
		b.opts.Log.Error("writing a letter", "err", err)
		for _, a := range batch {
			b.set(a, notSent(protocol.ReasonRefused), true)
		}
		return
	}
	for _, a := range batch {
		a.letter = f.Next
	}
	b.open = f.Next
}

// expire gives up on messages the game never answered about.
func (b *Bridge) expire() {
	b.mu.Lock()
	defer b.mu.Unlock()
	keep := b.queue[:0]
	for _, a := range b.queue {
		if time.Since(a.started) > readWithin {
			b.set(a, notSent(protocol.ReasonNoGame), true)
		} else {
			keep = append(keep, a)
		}
	}
	b.queue = keep
	for _, a := range b.actions {
		if !a.final && a.letter != 0 && time.Since(a.started) > answerWithin {
			b.set(a, notSent(protocol.ReasonUnseen), true)
		}
	}
}

func (b *Bridge) dropAll(why protocol.Reason) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.queue = nil
	for _, a := range b.actions {
		if !a.final {
			b.set(a, notSent(why), true)
		}
	}
}
