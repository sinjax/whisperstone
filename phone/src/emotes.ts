// The game's own emotes, by the names it knows them by. Only ones that show in chat:
// the game confirms an emote by printing it. With a target, most are done to the target.
export interface Emote {
  token: string;
  label: string;
  icon: string;
}

const group = (title: string, ...emotes: [string, string, string][]) => ({
  title,
  emotes: emotes.map(([token, label, icon]): Emote => ({ token, label, icon })),
});

export const EMOTES = [
  group(
    'Friendly',
    ['WAVE', 'Wave', '👋'],
    ['HELLO', 'Hello', '😀'],
    ['BYE', 'Goodbye', '🫡'],
    ['THANK', 'Thank you', '🙏'],
    ['YW', "You're welcome", '😌'],
    ['APOLOGIZE', 'Sorry', '😔'],
    ['HUG', 'Hug', '🤗'],
    ['HIGHFIVE', 'High five', '🙌'],
    ['PAT', 'Pat', '🤚'],
    ['SMILE', 'Smile', '🙂'],
    ['WINK', 'Wink', '😉'],
    ['BOW', 'Bow', '🙇'],
    ['SALUTE', 'Salute', '💂'],
  ),
  group(
    'Celebrate',
    ['CHEER', 'Cheer', '🎉'],
    ['CLAP', 'Clap', '👏'],
    ['CONGRATULATE', 'Congratulate', '🏆'],
    ['DANCE', 'Dance', '💃'],
    ['LAUGH', 'Laugh', '😂'],
    ['ROFL', 'Roll about laughing', '🤣'],
    ['FLEX', 'Flex', '💪'],
    ['ROAR', 'Roar', '🦁'],
    ['VICTORY', 'Victory', '✌️'],
    ['DRINK', 'Drink', '🍺'],
  ),
  group(
    'With the party',
    ['READY', 'Ready', '✅'],
    ['WAIT', 'Wait', '✋'],
    ['NOD', 'Yes', '👍'],
    ['NO', 'No', '👎'],
    ['FOLLOW', 'Follow me', '🚶'],
    ['CHARGE', 'Charge', '⚔️'],
    ['INCOMING', 'Incoming', '🚨'],
    ['FLEE', 'Run away', '🏃'],
    ['HEALME', 'Heal me', '❤️‍🩹'],
    ['HELPME', 'Help me', '🆘'],
    ['OOM', 'Out of mana', '💧'],
    ['BRB', 'Back soon', '⏳'],
  ),
  group(
    'Feelings',
    ['SHRUG', 'Shrug', '🤷'],
    ['FACEPALM', 'Facepalm', '🤦'],
    ['CRY', 'Cry', '😢'],
    ['SIGH', 'Sigh', '😮‍💨'],
    ['BLUSH', 'Blush', '😊'],
    ['SURPRISED', 'Surprised', '😮'],
    ['CONFUSED', 'Confused', '😕'],
    ['ANGRY', 'Angry', '😠'],
    ['SCARED', 'Scared', '😱'],
    ['BORED', 'Bored', '😐'],
    ['YAWN', 'Yawn', '🥱'],
  ),
  group(
    'Silly',
    ['CHICKEN', 'Chicken', '🐔'],
    ['TRAIN', 'Train', '🚂'],
    ['JOKE', 'Joke', '🃏'],
    ['BOOP', 'Boop', '👉'],
    ['BONK', 'Bonk', '🔨'],
    ['MOO', 'Moo', '🐄'],
    ['KISS', 'Blow a kiss', '😘'],
    ['FLIRT', 'Flirt', '😏'],
    ['RASP', 'Raspberry', '😛'],
    ['BEG', 'Beg', '🥺'],
    ['KNEEL', 'Kneel', '🧎'],
    ['SLEEP', 'Sleep', '😴'],
  ),
];
