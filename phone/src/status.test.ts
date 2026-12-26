import { describe, expect, it } from 'vitest';
import { NOT_PAIRED_COPY, StatusBar, statusLine } from './status';

describe('statusLine', () => {
  it('says what the game is doing', () => {
    expect(statusLine('connected', { game: 'ready' })).toEqual({ text: 'Connected', level: 'ok' });
    expect(statusLine('connected', { game: 'ready', locked: true }).text).toBe('The game has locked chat');
    expect(statusLine('connected', { game: 'off' }).text).toBe("WoW isn't running");
    expect(statusLine('connected', { game: 'waiting' }).text).toContain('/ws start');
    expect(statusLine('connected', { game: 'deaf' }).level).toBe('warn');
  });
  it('connection problems win', () => {
    expect(statusLine('disconnected', { game: 'ready' }).level).toBe('block');
    expect(statusLine('not_paired', { game: 'ready' })).toEqual({ text: 'Not paired', level: 'block' });
  });
});

it('the pairing screen shows only when not paired', () => {
  document.body.replaceChildren();
  const bar = new StatusBar(document.body);
  bar.update('connecting', null);
  expect(bar.notPaired.hidden).toBe(true);
  bar.update('not_paired', null);
  expect(bar.notPaired.hidden).toBe(false);
  expect(bar.notPaired.textContent).toContain(NOT_PAIRED_COPY);
});
