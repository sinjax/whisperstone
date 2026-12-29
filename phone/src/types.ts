// Wire types mirroring docs/protocol.md and companion/internal/protocol.

export type Channel =
  | 'say'
  | 'yell'
  | 'whisper'
  | 'party'
  | 'party_leader'
  | 'raid'
  | 'raid_leader'
  | 'raid_warning'
  | 'guild'
  | 'officer'
  | 'channel'
  | 'emote'
  | 'system';

export interface Message {
  id: string;
  time: string;
  /** One of Channel; kept as string so unknown values from a newer server still render. */
  channel: Channel | (string & {});
  channel_name?: string;
  sender?: string;
  sender_realm?: string;
  text: string;
  outgoing?: boolean;
}

export interface Status {
  /** off: not running. waiting: can't be seen. deaf, full: can't receive until it restarts. */
  game: 'off' | 'waiting' | 'ready' | 'deaf' | 'full';
  /** The game has locked chat for add-ons. */
  locked?: boolean;
}

export type Kind = 'SAY' | 'YELL' | 'WHISPER' | 'PARTY' | 'RAID' | 'GUILD' | 'CHANNEL' | 'EMOTE' | 'CANCEL';

/** One thing to do in the game. */
export interface Action {
  kind: Kind;
  /** The player to whisper, or the id to cancel; otherwise empty. */
  to: string;
  /** The message, or the emote's name in the game. */
  text: string;
}

export interface SendResult {
  id: string;
  /** held isn't final: it waits for a button press in the game. */
  outcome: 'sent' | 'not_sent' | 'held';
  /** See REASON_COPY in compose.ts. */
  reason?: string;
}

export type ServerFrame =
  | { type: 'challenge'; nonce: string }
  | { type: 'history'; messages: Message[] }
  | { type: 'message'; message: Message }
  | ({ type: 'send_result' } & SendResult)
  | { type: 'status'; status: Status };

export const MAX_MESSAGE_BYTES = 255;
/** Server rejects a send whose ts is more than 10 s old; the phone resends only inside this window. */
export const SEND_WINDOW_MS = 10_000;
