// Writing side of the page: pick a channel, write, send. Each message gets its own line
// above the box until the game has shown it, so the next one can be written meanwhile.
import { WOW_COLORS } from './channels';
import { EMOTES } from './emotes';
import { utf8Length } from './hmac';
import { MAX_MESSAGE_BYTES, type Action, type Channel, type Kind, type SendResult } from './types';

export interface ComposeDeps {
  /** Send an action; returns its id, or null when it can't be sent at all. */
  act(action: Action): string | null;
}

export const REASON_COPY: Record<string, string> = {
  no_connection: "your PC can't be reached",
  lost_touch: 'the connection dropped, so check the chat before sending it again',
  no_game: "the game isn't connected",
  locked: 'the game has locked chat here',
  no_group: "you're not in a group",
  no_channel: "you're not in General here",
  no_guild: "you're not in a guild",
  no_player: 'nobody by that name is online',
  expired: 'no button was pressed in time',
  refused: "the game wouldn't send it",
  unseen: "it never showed in the game's chat, so check before sending it again",
  too_long: "it's too long",
  invalid_text: "the game can't take that text",
  stale: "it took too long, or your phone's clock is wrong",
};

type ChatKind = Exclude<Kind, 'EMOTE' | 'CANCEL'>;
const CHANNELS: { kind: ChatKind; label: string; channel: Channel }[] = [
  { kind: 'SAY', label: 'Say', channel: 'say' },
  { kind: 'CHANNEL', label: 'General', channel: 'channel' },
  { kind: 'PARTY', label: 'Party', channel: 'party' },
  { kind: 'WHISPER', label: 'Whisper', channel: 'whisper' },
  { kind: 'GUILD', label: 'Guild', channel: 'guild' },
  { kind: 'RAID', label: 'Raid', channel: 'raid' },
  { kind: 'YELL', label: 'Yell', channel: 'yell' },
];
/** General is /1 in the game. */
const GENERAL = '1';
const channelOf = (kind: ChatKind) => CHANNELS.find((c) => c.kind === kind)!;

/** The game's own commands for picking a channel, for hands that type them anyway. */
const COMMANDS: Record<string, ChatKind> = {
  s: 'SAY', say: 'SAY', y: 'YELL', yell: 'YELL', p: 'PARTY', party: 'PARTY', g: 'GUILD', guild: 'GUILD',
  '1': 'CHANNEL', general: 'CHANNEL', ra: 'RAID', raid: 'RAID', w: 'WHISPER', whisper: 'WHISPER', t: 'WHISPER', tell: 'WHISPER', r: 'WHISPER', reply: 'WHISPER',
};
const NEWLINES = /\r\n|[\r\n\u2028\u2029\u0085]/g;
/** Show the byte count only when the end is near. */
const COUNT_FROM = 200;

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls: string, text?: string): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  e.className = cls;
  if (text !== undefined) e.textContent = text;
  return e;
}

function button(cls: string, text: string, onClick: () => void): HTMLButtonElement {
  const b = el('button', cls, text);
  b.type = 'button';
  // Keep the keyboard up: a tap must not take focus from the box.
  b.addEventListener('pointerdown', (ev) => ev.preventDefault());
  b.addEventListener('click', onClick);
  return b;
}

interface Outgoing {
  action: Action;
  label: string;
  row: HTMLElement;
}

export class Compose {
  readonly root = el('div', 'compose');
  readonly outbox = el('ul', 'outbox');
  readonly emotes = el('div', 'emotes');
  readonly to = el('input', 'compose-to');
  readonly textarea = el('textarea', 'compose-input');
  readonly counter = el('div', 'compose-counter');
  readonly sendButton: HTMLButtonElement;
  readonly emoteButton: HTMLButtonElement;
  readonly chips = {} as Record<ChatKind, HTMLButtonElement>;
  private readonly toRow = el('label', 'compose-to-row', 'To');

  kind: ChatKind = 'SAY';
  private lastWhisperer = '';
  private readonly out = new Map<string, Outgoing>();

  constructor(
    host: HTMLElement,
    private readonly deps: ComposeDeps,
  ) {
    this.outbox.setAttribute('aria-live', 'polite');
    this.outbox.setAttribute('aria-label', 'Messages on their way');

    const chips = el('div', 'compose-shortcuts');
    chips.setAttribute('role', 'group');
    chips.setAttribute('aria-label', 'Channel');
    for (const { kind, label, channel } of CHANNELS) {
      const chip = button('chip', label, () => this.choose(kind));
      chip.style.setProperty('--chip', WOW_COLORS[channel]);
      this.chips[kind] = chip;
      chips.append(chip);
    }

    this.to.type = 'text';
    this.to.placeholder = 'Full name, with the surname';
    this.to.autocomplete = 'off';
    this.to.spellcheck = false;
    this.to.maxLength = 60;
    this.toRow.append(this.to);
    this.to.addEventListener('input', () => this.refresh());
    this.to.addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter' && !ev.isComposing) {
        ev.preventDefault();
        this.textarea.focus();
      }
    });

    this.buildEmotes();
    this.emoteButton = button('btn btn-quiet btn-emote tap', '🙂', () => this.toggleEmotes(!!this.emotes.hidden));
    this.emoteButton.setAttribute('aria-label', 'Emotes');

    this.textarea.rows = 1;
    this.textarea.setAttribute('aria-label', 'Message');
    this.textarea.setAttribute('enterkeyhint', 'send');
    this.textarea.autocapitalize = 'sentences';
    this.textarea.addEventListener('input', () => this.onInput());
    this.textarea.addEventListener('focus', () => this.toggleEmotes(false));
    this.textarea.addEventListener('keydown', (ev) => {
      if (ev.key === 'Enter' && !ev.isComposing) {
        ev.preventDefault();
        this.submit();
      }
    });

    this.sendButton = button('btn btn-send tap', 'Send', () => this.submit());
    const row = el('div', 'compose-row');
    row.append(this.emoteButton, this.textarea, this.sendButton);
    this.root.append(this.outbox, this.emotes, chips, this.toRow, row, this.counter);
    host.append(this.root);
    this.refresh();
  }

  /** Answer this player. The words already in the box stay. */
  replyTo(name: string): void {
    this.to.value = name;
    this.choose('WHISPER', name);
    this.textarea.focus();
  }

  /** Whoever whispered last is who Whisper offers next. Never changes a name in use. */
  setLastWhisperer(name: string): void {
    this.lastWhisperer = name;
  }

  choose(kind: ChatKind, to?: string): void {
    // A second tap on Whisper moves on to whoever whispered last.
    if (kind === 'WHISPER' && to === undefined && this.lastWhisperer && (this.kind === kind || !this.to.value.trim())) {
      this.to.value = this.lastWhisperer;
    }
    this.kind = kind;
    this.toggleEmotes(false);
    this.refresh();
    if (kind === 'WHISPER' && !this.to.value.trim()) this.to.focus();
  }

  handleResult(result: SendResult): void {
    const item = this.out.get(result.id);
    if (!item) return;
    if (result.outcome === 'sent' || result.reason === 'cancelled') {
      this.remove(result.id); // the chat shows it now
    } else if (result.outcome === 'held') {
      this.show(item, 'held', 'Press any button on your controller to send', [
        button('btn btn-quiet btn-small', 'Cancel', () => this.deps.act({ kind: 'CANCEL', to: result.id, text: '' })),
      ]);
    } else {
      this.failed(result.id, item, result.reason ?? '');
    }
  }

  private failed(id: string, item: Outgoing, reason: string): void {
    this.show(item, 'failed', `Not sent: ${REASON_COPY[reason] ?? 'something went wrong'}`, [
      button('btn btn-quiet btn-small', 'Try again', () => {
        this.remove(id);
        this.send(item.action, item.label);
      }),
      button('btn btn-quiet btn-small', 'Dismiss', () => this.remove(id)),
    ]);
  }

  private remove(id: string): void {
    this.out.get(id)?.row.remove();
    this.out.delete(id);
  }

  private show(item: Outgoing, state: string, note: string, buttons: HTMLElement[]): void {
    item.row.dataset.state = state;
    const words = el('div', 'outbox-words');
    words.append(el('div', 'outbox-text', item.label), el('div', 'outbox-note', note));
    item.row.replaceChildren(words, ...buttons);
  }

  private send(action: Action, label: string): void {
    const item: Outgoing = { action, label, row: el('li', 'outbox-item') };
    const color = action.kind === 'EMOTE' ? 'emote' : channelOf(action.kind as ChatKind).channel;
    item.row.style.setProperty('--ch', WOW_COLORS[color]);
    this.outbox.append(item.row);
    const id = this.deps.act(action);
    if (id === null) {
      const local = `unsent-${Math.random()}`;
      this.out.set(local, item);
      this.failed(local, item, 'no_connection');
      return;
    }
    this.out.set(id, item);
    this.show(item, 'sending', 'Sending…', []);
  }

  private target(): string {
    if (this.kind === 'CHANNEL') return GENERAL;
    return this.kind === 'WHISPER' ? this.to.value.trim() : '';
  }

  private canSend(): boolean {
    const text = this.textarea.value.trim();
    if (!text || text.startsWith('/') || utf8Length(text) > MAX_MESSAGE_BYTES) return false;
    return this.kind !== 'WHISPER' || this.target() !== '';
  }

  private submit(): void {
    if (!this.canSend()) return;
    const text = this.textarea.value.trim();
    const { kind } = this;
    this.send({ kind, to: this.target(), text }, `${kind === 'WHISPER' ? `To ${this.target()}: ` : ''}${text}`);
    this.textarea.value = '';
    this.refresh();
    this.textarea.focus();
  }

  private buildEmotes(): void {
    this.emotes.hidden = true;
    for (const { title, emotes } of EMOTES) {
      const grid = el('div', 'emote-grid');
      for (const e of emotes) {
        const b = button('emote', '', () => {
          this.toggleEmotes(false);
          this.send({ kind: 'EMOTE', to: '', text: e.token }, `${e.icon} ${e.label}`);
        });
        const icon = el('span', 'emote-icon', e.icon);
        icon.setAttribute('aria-hidden', 'true');
        b.append(icon, el('span', 'emote-label', e.label));
        b.dataset.token = e.token;
        grid.append(b);
      }
      this.emotes.append(el('h2', 'emote-title', title), grid);
    }
  }

  private toggleEmotes(open: boolean): void {
    if (open !== !!this.emotes.hidden) return;
    this.emotes.hidden = !open;
    this.emoteButton.setAttribute('aria-expanded', String(open));
    if (open) this.textarea.blur(); // the keyboard would cover them
  }

  private onInput(): void {
    const value = this.textarea.value.replace(NEWLINES, ' ');
    if (value !== this.textarea.value) this.textarea.value = value;
    const command = /^\/([a-z0-9]+) (.*)$/i.exec(value);
    const kind = command && COMMANDS[command[1].toLowerCase()];
    if (command && kind) {
      this.textarea.value = command[2];
      this.choose(kind);
    }
    this.refresh();
  }

  private refresh(): void {
    const { channel, label } = channelOf(this.kind);
    const to = this.target();
    this.root.style.setProperty('--ch', WOW_COLORS[channel]);
    for (const c of CHANNELS) this.chips[c.kind].setAttribute('aria-pressed', String(c.kind === this.kind));
    this.toRow.hidden = this.kind !== 'WHISPER';
    this.textarea.placeholder = this.kind === 'WHISPER' ? (to ? `Whisper to ${to}` : 'Whisper') : label;

    const bytes = utf8Length(this.textarea.value.trim());
    const over = bytes - MAX_MESSAGE_BYTES;
    const command = this.textarea.value.trimStart().startsWith('/');
    this.counter.hidden = !command && bytes < COUNT_FROM;
    this.counter.classList.toggle('over', command || over > 0);
    this.counter.textContent = command
      ? "The game's / commands don't work from here"
      : over > 0
        ? `Too long by ${over}`
        : `${bytes} / ${MAX_MESSAGE_BYTES}`;
    this.sendButton.disabled = !this.canSend();
  }
}
