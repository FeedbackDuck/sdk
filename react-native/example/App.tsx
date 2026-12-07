import { useEffect } from 'react';
import { Platform, Pressable, SafeAreaView, StyleSheet, Switch, Text, View } from 'react-native';
import { StatusBar } from 'expo-status-bar';
import { FeedbackDuck, useFeedbackDuckState } from '@feedback-duck/react-native';

export default function App() {
  const state = useFeedbackDuckState();

  useEffect(() => {
    FeedbackDuck.configure({
      appId: 'feedback-duck-example',
      appName: 'Feedback Duck Example',
      endpoint: 'https://feedback.example.com',
      bubble: 'on',
      shake: 'on',
      fields: {
        title: 'optional',
        email: 'optional',
        screenshot: 'optional',
        markup: true,
        voice: 'optional',
      },
      types: [
        {
          kind: 'bug',
          label: 'Bug',
          icon: { ios: 'ladybug', android: 'bug_report' },
        },
        {
          kind: 'idea',
          label: 'Idea',
          icon: { ios: 'lightbulb', android: 'lightbulb' },
        },
        {
          kind: 'other',
          label: 'Other',
          icon: { ios: 'bubble.left', android: 'chat_bubble' },
        },
      ],
    });
  }, []);

  return (
    <SafeAreaView style={styles.container}>
      <StatusBar style="auto" />
      <View style={styles.card}>
        <Text style={styles.title}>Feedback Duck</Text>
        <Text style={styles.subtitle}>Native iOS &amp; Android SDK from React Native</Text>

        <Pressable style={styles.button} onPress={() => FeedbackDuck.present()}>
          <Text style={styles.buttonText}>Open Send Feedback</Text>
        </Pressable>

        <View style={styles.row}>
          <Text style={styles.label}>Show floating bubble</Text>
          <Switch
            value={state.bubbleEnabled}
            onValueChange={(enabled) => FeedbackDuck.setBubbleEnabled(enabled)}
          />
        </View>

        <View style={styles.row}>
          <Text style={styles.label}>Shake to send feedback</Text>
          <Switch
            value={state.shakeEnabled}
            onValueChange={(enabled) => FeedbackDuck.setShakeEnabled(enabled)}
          />
        </View>

        <View style={styles.statusBox}>
          <Text style={styles.statusText}>hasWaitingDraft: {String(state.hasWaitingDraft)}</Text>
          <Text style={styles.statusText}>isPresented: {String(state.isPresented)}</Text>
        </View>
      </View>
    </SafeAreaView>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
    backgroundColor: '#f4f5f7',
    justifyContent: 'center',
    padding: 24,
  },
  card: {
    backgroundColor: '#ffffff',
    borderRadius: 14,
    padding: 20,
    borderWidth: 1,
    borderColor: '#e1e4e8',
    gap: 16,
  },
  title: {
    fontSize: 28,
    fontWeight: '700',
    color: '#22272f',
  },
  subtitle: {
    fontSize: 15,
    color: '#5f6877',
  },
  button: {
    backgroundColor: '#495464',
    borderRadius: 12,
    height: 52,
    alignItems: 'center',
    justifyContent: 'center',
  },
  buttonText: {
    color: '#ffffff',
    fontSize: 16,
    fontWeight: '600',
  },
  row: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  label: {
    fontSize: 16,
    color: '#22272f',
  },
  statusBox: {
    backgroundColor: '#f4f5f7',
    borderRadius: 10,
    padding: 12,
    gap: 4,
  },
  statusText: {
    fontSize: 13,
    color: '#5f6877',
    fontFamily: Platform.select({ ios: 'Menlo', android: 'monospace' }),
  },
});
