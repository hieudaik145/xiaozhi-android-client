/// Label must match the wake engine packaged in this build. This is not a
/// runtime keyword editor and does not change or license any model weights.
const robotWakePhrase = String.fromEnvironment(
  'ROBOTAI_WAKE_PHRASE',
  defaultValue: 'Hey Robot',
);
