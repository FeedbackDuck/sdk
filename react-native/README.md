# Feedback Duck for React Native

In-app feedback for Expo and React Native apps.
This module opens the native iOS (SwiftUI) and Android (Jetpack Compose) Feedback Duck UI.
It does not rebuild the form, bubble, screenshot editor, or voice recorder in JavaScript.

## Requirements

- Expo SDK 58 or later with React Native 0.88 or later (New Architecture)
- Node 22.13 or later (or 24.3 or later)
- iOS 17 or later
- Android minSdk 26 or later
- A development build (Expo Go is not supported)

## Install

### Expo

Install the release tarball:

```bash
npx expo install https://github.com/FeedbackDuck/sdk/releases/download/v3.2.2/feedback-duck-react-native-3.2.2.tgz
```

You can also install with npm, yarn, pnpm, or bun:

```bash
npm install https://github.com/FeedbackDuck/sdk/releases/download/v3.2.2/feedback-duck-react-native-3.2.2.tgz
yarn add https://github.com/FeedbackDuck/sdk/releases/download/v3.2.2/feedback-duck-react-native-3.2.2.tgz
pnpm add https://github.com/FeedbackDuck/sdk/releases/download/v3.2.2/feedback-duck-react-native-3.2.2.tgz
bun add https://github.com/FeedbackDuck/sdk/releases/download/v3.2.2/feedback-duck-react-native-3.2.2.tgz
```

Add the config plugin to `app.json`:

```json
{
  "expo": {
    "plugins": [
      [
        "@feedback-duck/react-native",
        {
          "voice": false
        }
      ]
    ]
  }
}
```

Then generate native projects and build a development client:

```bash
npx expo prebuild --clean
npx expo run:ios
npx expo run:android
```

### Bare React Native

Install Expo Modules first in your bare React Native project:

```bash
npx install-expo-modules@latest
```

Then install `@feedback-duck/react-native` from the release tarball:

```bash
npm install https://github.com/FeedbackDuck/sdk/releases/download/v3.2.2/feedback-duck-react-native-3.2.2.tgz
cd ios && pod install
```

Set your iOS deployment target to `17.0` or higher and your Android `minSdkVersion` to `26` or higher.

## Voice permissions and build properties

Set `"voice": true` in the config plugin options when you enable voice notes:

```json
{
  "expo": {
    "plugins": [
      [
        "@feedback-duck/react-native",
        {
          "voice": true,
          "microphonePermission": "Allow this app to record voice notes for feedback.",
          "speechRecognitionPermission": "Allow this app to transcribe voice notes on your device."
        }
      ]
    ]
  }
}
```

When `voice` is `true`, the plugin adds `NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` on iOS, and `android.permission.RECORD_AUDIO` on Android.
The plugin also sets `ios.deploymentTarget` to at least `17.0` and `android.minSdkVersion` to at least `26`.
If you already use `expo-build-properties`, keep `ios.deploymentTarget` at `17.0` or higher and `android.minSdkVersion` at `26` or higher.

## Screen video

Set `fields.video` to `'optional'` to show "Record screen" in the form and on a long-press of the bubble.
Video is a native H.264 screen capture, up to 30 s, with no audio track. The recorder runs in the native SDK, not in JavaScript.

```tsx
FeedbackDuck.configure({
  appId: 'my-app',
  appName: 'My App',
  endpoint: 'https://feedback.example.com',
  fields: { video: 'optional' },
});
```

- Default is `'off'`.
- Private repos only. A non-null `publicRepo` forces video off, the same as `email`, `screenshot`, and `voice`.
- No extra permission or config plugin option is needed. Screen capture is in-process.

## Usage

Configure the SDK at app launch:

```tsx
import { useEffect } from 'react';
import { Button } from 'react-native';
import { FeedbackDuck, useFeedbackDuckState } from '@feedback-duck/react-native';

export function App() {
  const state = useFeedbackDuckState();

  useEffect(() => {
    FeedbackDuck.configure({
      appId: 'my-app',
      appName: 'My App',
      endpoint: 'https://feedback.example.com',
      bubble: 'beta',
      shake: 'beta',
      fields: {
        title: 'optional',
        email: 'optional',
        screenshot: 'optional',
        markup: true,
        voice: 'off',
        video: 'off',
      },
      types: [
        { kind: 'bug', label: 'Problem', icon: { ios: 'exclamationmark.triangle', android: 'warning' } },
        { kind: 'idea', label: 'Request', icon: { ios: 'lightbulb', android: 'lightbulb' } },
      ],
      sounds: {
        enabled: true,
        open: 'bundled',
        sent: 'bundled',
      },
    });
  }, []);

  return <Button title="Send feedback" onPress={() => FeedbackDuck.present()} />;
}
```

## API

- `FeedbackDuck.configure(config)`: Configures the native SDK and attaches the overlay when `attachOverlay` is not `false`. An invalid endpoint logs an error and disables the SDK without crashing.
- `FeedbackDuck.present()`: Opens the native feedback screen.
- `FeedbackDuck.setBubbleEnabled(enabled)`: Updates and saves the floating bubble toggle.
- `FeedbackDuck.setShakeEnabled(enabled)`: Updates and saves the shake trigger toggle.
- `FeedbackDuck.attachOverlay()` / `FeedbackDuck.detachOverlay()`: Controls the host-less overlay manually.
- `FeedbackDuck.getState()`: Returns `{ bubbleEnabled, shakeEnabled, hasWaitingDraft, isPresented }`.
- `FeedbackDuck.addStateListener(listener)`: Subscribes to native state updates. Returns `{ remove() }`.
- `useFeedbackDuckState()`: React hook that returns live `FeedbackDuckState`.

See the root [API contract](../docs/API.md) for full option details, string keys, and store privacy labels.

## License

MIT. See [LICENSE](./LICENSE).
