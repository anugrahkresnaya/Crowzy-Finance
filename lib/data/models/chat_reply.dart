/// One read-only lookup the model asked the app to run on the user's records.
class AiToolCall {
  const AiToolCall({required this.id, required this.name, required this.input});

  final String id;
  final String name;
  final Map<String, dynamic> input;
}

/// What the `chat-qa` Edge Function sends back: the answer, or the lookups the
/// model needs first. In the second case the app answers them (on the device,
/// where the data is) and asks again, handing back [ChatToolRequest.assistantContent]
/// unchanged as the model's side of the exchange.
sealed class ChatReply {
  const ChatReply();

  /// Reads a response body, or returns null if it is not a successful reply.
  static ChatReply? tryParse(Object? data) {
    if (data is! Map || data['ok'] != true) return null;

    final answer = data['answer'];
    if (answer is String) return ChatAnswer(answer);

    final calls = data['tool_calls'];
    final content = data['assistant_content'];
    if (calls is! List || calls.isEmpty || content is! List) return null;

    final parsed = <AiToolCall>[];
    for (final call in calls) {
      if (call is! Map || call['id'] is! String || call['name'] is! String) return null;
      final input = call['input'];
      parsed.add(
        AiToolCall(
          id: call['id'] as String,
          name: call['name'] as String,
          input: input is Map ? Map<String, dynamic>.from(input) : const {},
        ),
      );
    }

    final blocks = <Map<String, dynamic>>[];
    for (final block in content) {
      if (block is! Map) return null;
      blocks.add(Map<String, dynamic>.from(block));
    }
    return ChatToolRequest(calls: parsed, assistantContent: blocks);
  }
}

final class ChatAnswer extends ChatReply {
  const ChatAnswer(this.text);

  final String text;
}

final class ChatToolRequest extends ChatReply {
  const ChatToolRequest({required this.calls, required this.assistantContent});

  final List<AiToolCall> calls;

  /// The model's turn, thinking blocks included, to send back as it came.
  final List<Map<String, dynamic>> assistantContent;
}
