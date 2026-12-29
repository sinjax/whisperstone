import { beforeEach, describe, expect, it, vi } from 'vitest';
import { Compose } from './compose';
import { EMOTES } from './emotes';
import type { Action } from './types';

let sent: Action[];
let compose: Compose;
let paired: boolean;

beforeEach(() => {
  document.body.replaceChildren();
  sent = [];
  paired = true;
  compose = new Compose(document.body, {
    act: (a) => (paired ? (sent.push(a), `id${sent.length}`) : null),
  });
});

function type(text: string) {
  compose.textarea.value = text;
  compose.textarea.dispatchEvent(new Event('input'));
}
const rows = () => [...compose.outbox.children] as HTMLElement[];
const press = (row: HTMLElement, label: string) =>
  [...row.querySelectorAll('button')].find((b) => b.textContent === label)!.click();

describe('sending', () => {
  it('sends to the chosen channel and is ready for the next message at once', () => {
    compose.chips.PARTY.click();
    type(' inc left ');
    compose.sendButton.click();
    expect(sent).toEqual([{ kind: 'PARTY', to: '', text: 'inc left' }]);
    expect(compose.textarea.value).toBe('');
    expect(rows()[0].textContent).toContain('Sending');
    compose.handleResult({ id: 'id1', outcome: 'sent' });
    expect(rows()).toHaveLength(0);
  });

  it('General goes to channel 1, by its button or by /1', () => {
    compose.chips.CHANNEL.click();
    type('anyone for the crypt?');
    compose.sendButton.click();
    compose.chips.SAY.click();
    type('/1 still looking');
    compose.sendButton.click();
    expect(sent).toEqual([
      { kind: 'CHANNEL', to: '1', text: 'anyone for the crypt?' },
      { kind: 'CHANNEL', to: '1', text: 'still looking' },
    ]);
  });

  it('Enter sends, but not while a keyboard is composing a word', () => {
    type('hi');
    compose.textarea.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', isComposing: true }));
    expect(sent).toHaveLength(0);
    compose.textarea.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' }));
    expect(sent).toEqual([{ kind: 'SAY', to: '', text: 'hi' }]);
  });

  it('a held message says what to do and can be cancelled', () => {
    type('hello');
    compose.sendButton.click();
    compose.handleResult({ id: 'id1', outcome: 'held' });
    expect(rows()[0].textContent).toContain('Press any button');
    press(rows()[0], 'Cancel');
    expect(sent[1]).toEqual({ kind: 'CANCEL', to: 'id1', text: '' });
    compose.handleResult({ id: 'id2', outcome: 'sent' }); // the cancel itself arrived
    expect(rows()).toHaveLength(1);
    compose.handleResult({ id: 'id1', outcome: 'not_sent', reason: 'cancelled' });
    expect(rows()).toHaveLength(0);
  });

  it('a failed message says why and can be tried again', () => {
    compose.chips.PARTY.click();
    type('hello');
    compose.sendButton.click();
    compose.handleResult({ id: 'id1', outcome: 'not_sent', reason: 'no_group' });
    expect(rows()[0].textContent).toContain("you're not in a group");
    press(rows()[0], 'Try again');
    expect(sent[1]).toEqual(sent[0]);
    expect(rows()).toHaveLength(1);
    compose.handleResult({ id: 'id2', outcome: 'not_sent', reason: 'no_group' });
    press(rows()[0], 'Dismiss');
    expect(rows()).toHaveLength(0);
  });

  it('keeps the words when nothing can be sent', () => {
    paired = false;
    type('hello');
    compose.sendButton.click();
    expect(rows()[0].textContent).toContain('hello');
    expect(rows()[0].textContent).toContain("your PC can't be reached");
  });

  it('counts bytes, not letters', () => {
    type('é'.repeat(127));
    expect(compose.sendButton.disabled).toBe(false);
    type('é'.repeat(128));
    expect(compose.sendButton.disabled).toBe(true);
    expect(compose.counter.textContent).toBe('Too long by 1');
  });
});

describe('whispers', () => {
  it('needs a name, and keeps a surname', () => {
    compose.chips.WHISPER.click();
    type('hi');
    expect(compose.sendButton.disabled).toBe(true);
    compose.to.value = ' First Last ';
    compose.to.dispatchEvent(new Event('input'));
    compose.sendButton.click();
    expect(sent).toEqual([{ kind: 'WHISPER', to: 'First Last', text: 'hi' }]);
  });

  it('a new whisper never changes who is being answered', () => {
    compose.replyTo('First Last');
    compose.setLastWhisperer('Other Person');
    type('for First');
    compose.sendButton.click();
    expect(sent[0].to).toBe('First Last');
    compose.chips.WHISPER.click(); // a second tap does
    expect(compose.to.value).toBe('Other Person');
  });

  it('answering keeps what was already typed', () => {
    type('on my way');
    compose.replyTo('First Last');
    expect(compose.textarea.value).toBe('on my way');
    expect(compose.kind).toBe('WHISPER');
  });
});

describe('slash commands', () => {
  it('ones that pick a channel do', () => {
    type('/p hello');
    expect(compose.kind).toBe('PARTY');
    expect(compose.textarea.value).toBe('hello');
  });

  it('others are refused, not said out loud', () => {
    type('/logout');
    expect(compose.sendButton.disabled).toBe(true);
    expect(compose.counter.hidden).toBe(false);
  });
});

describe('emotes', () => {
  it('one tap sends one and puts the list away', () => {
    expect(compose.emotes.hidden).toBe(true);
    compose.emoteButton.click();
    expect(compose.emotes.hidden).toBe(false);
    compose.emotes.querySelector<HTMLButtonElement>('[data-token=WAVE]')!.click();
    expect(sent).toEqual([{ kind: 'EMOTE', to: '', text: 'WAVE' }]);
    expect(compose.emotes.hidden).toBe(true);
    expect(rows()[0].textContent).toContain('Wave');
  });

  it('each is listed once', () => {
    const tokens = EMOTES.flatMap((g) => g.emotes.map((e) => e.token));
    expect(new Set(tokens).size).toBe(tokens.length);
  });
});

it('chat text from other players is never treated as page code', () => {
  const spy = vi.fn();
  (window as any).pwned = spy;
  compose.replyTo('<img src=x onerror=pwned()>');
  type('<b>hi</b>');
  compose.sendButton.click();
  expect(compose.root.querySelector('img, b')).toBeNull();
});
