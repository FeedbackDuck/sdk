import 'package:feedback_duck/feedback_duck.dart';
import 'package:flutter/material.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FeedbackDuckExampleApp());
}

class FeedbackDuckExampleApp extends StatefulWidget {
  const FeedbackDuckExampleApp({super.key});

  @override
  State<FeedbackDuckExampleApp> createState() => _FeedbackDuckExampleAppState();
}

class _FeedbackDuckExampleAppState extends State<FeedbackDuckExampleApp> {
  @override
  void initState() {
    super.initState();
    FeedbackDuck.configure(
      const FeedbackDuckConfig(
        appId: 'feedback-duck-example',
        appName: 'Feedback Duck Example',
        endpoint: 'https://feedback.example.com',
        bubble: FeedbackDuckTrigger.on,
        shake: FeedbackDuckTrigger.on,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Feedback Duck Example',
      home: Scaffold(
        appBar: AppBar(title: const Text('Feedback Duck Example')),
        body: Center(
          child: ValueListenableBuilder<FeedbackDuckState>(
            valueListenable: FeedbackDuck.state,
            builder: (BuildContext context, FeedbackDuckState state, _) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ElevatedButton(
                    onPressed: FeedbackDuck.present,
                    child: const Text('Send feedback'),
                  ),
                  const SizedBox(height: 16),
                  Text('Bubble enabled: ${state.bubbleEnabled}'),
                  Text('Shake enabled: ${state.shakeEnabled}'),
                  Text('Has waiting draft: ${state.hasWaitingDraft}'),
                  Text('Presented: ${state.isPresented}'),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
