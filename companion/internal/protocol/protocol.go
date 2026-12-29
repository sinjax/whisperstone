// Package protocol holds the types shared by the chat log reader, the sender
// and the phone-facing server. The wire format is documented in
// docs/protocol.md; keep the two in sync.
package protocol

// Channel is the kind of chat line, mapped from WoW's chat log prefixes.
type Channel string

const (
	ChannelSay         Channel = "say"
	ChannelYell        Channel = "yell"
	ChannelWhisper     Channel = "whisper"
	ChannelParty       Channel = "party"
	ChannelPartyLeader Channel = "party_leader"
	ChannelRaid        Channel = "raid"
	ChannelRaidLeader  Channel = "raid_leader"
	ChannelRaidWarning Channel = "raid_warning"
	ChannelGuild       Channel = "guild"
	ChannelOfficer     Channel = "officer"
	ChannelNumbered    Channel = "channel" // General, Trade, LocalDefense, LFG, ...
	ChannelEmote       Channel = "emote"
	ChannelSystem      Channel = "system"
)

// Message is one parsed chat log line.
type Message struct {
	ID          string  `json:"id"`   // assigned by the hub, monotonically increasing
	Time        string  `json:"time"` // as written in the log, e.g. "11/14 18:02:11.204"
	Channel     Channel `json:"channel"`
	ChannelName string  `json:"channel_name,omitempty"` // e.g. "2. Trade - City" for numbered channels
	Sender      string  `json:"sender,omitempty"`
	SenderRealm string  `json:"sender_realm,omitempty"`
	Text        string  `json:"text"`
	Outgoing    bool    `json:"outgoing,omitempty"` // true for "To [Name]: ..." whispers
}

// Outcome of a send request.
type Outcome string

const (
	OutcomeSent    Outcome = "sent"
	OutcomeNotSent Outcome = "not_sent"
	// OutcomeHeld is not final: the message waits for the player's next button press.
	OutcomeHeld Outcome = "held"
)

// Reason explains a not_sent outcome. The set is closed (plan KTD7).
type Reason string

const (
	ReasonNotFocused       Reason = "not_focused"
	ReasonFocusLost        Reason = "focus_lost"
	ReasonTooLong          Reason = "too_long"
	ReasonInvalidText      Reason = "invalid_text"
	ReasonInputUnavailable Reason = "input_unavailable"
	ReasonStale            Reason = "stale"

	// Whisperstone's, from the add-on itself.
	ReasonNoGame    Reason = "no_game"    // the game isn't running, or can't be seen
	ReasonLocked    Reason = "locked"     // the game has locked chat for add-ons
	ReasonNoChannel Reason = "no_channel" // not in that numbered channel
	ReasonNoGroup   Reason = "no_group"   // not in a party or raid
	ReasonNoGuild   Reason = "no_guild"
	ReasonNoPlayer  Reason = "no_player" // nobody of that name is online
	ReasonExpired   Reason = "expired"   // no button was pressed in time
	ReasonCancelled Reason = "cancelled"
	ReasonRefused   Reason = "refused" // the game would not send it
	ReasonUnseen    Reason = "unseen"  // handed over, but never seen in chat
)

// MaxMessageBytes is WoW's chat edit box limit in UTF-8 bytes.
const MaxMessageBytes = 255

// MaxPasteBytes caps paste mode (WeakAura strings and the like). It keeps
// the clipboard property inside one X request (about 256 KiB without the
// BIG-REQUESTS extension).
const MaxPasteBytes = 192 << 10

// Mode is how a phone message is delivered.
type Mode int

const (
	// ModeChat opens a clean chat box, pastes one line and presses Enter.
	ModeChat Mode = iota
	// ModePaste pastes into whichever WoW text box has focus, without Enter.
	ModePaste
)

// SendResult is the final result of one send request.
type SendResult struct {
	ID      string  `json:"id"`
	Outcome Outcome `json:"outcome"`
	Reason  Reason  `json:"reason,omitempty"`
}

// Action is one thing to do in the game, from the phone.
type Action struct {
	Kind string // SAY, YELL, WHISPER, PARTY, RAID, GUILD, CHANNEL, EMOTE or CANCEL
	To   string // the player to whisper, or the id to cancel
	Text string // the message, or the emote's name in the game
	Late bool   // too old to start now; still good for asking what became of its id
}

// GameState says whether messages can reach the game.
type GameState string

const (
	GameOff     GameState = "off"     // not running
	GameWaiting GameState = "waiting" // running, but the add-on can't be seen
	GameReady   GameState = "ready"
	GameDeaf    GameState = "deaf" // can be read, but can't receive until it restarts
	GameFull    GameState = "full" // has taken all the letters one run can
)

// Status is the service health shown on the phone status line.
type Status struct {
	WoWFocused     bool   `json:"wow_focused"`
	LogFresh       bool   `json:"log_fresh"`
	LastLogAt      string `json:"last_log_at,omitempty"` // RFC 3339
	InputAvailable bool   `json:"input_available"`
	InstancePaused bool   `json:"instance_paused"`

	// Whisperstone reports these instead of the ones above.
	Game   GameState `json:"game,omitempty"`
	Locked bool      `json:"locked,omitempty"`
}
