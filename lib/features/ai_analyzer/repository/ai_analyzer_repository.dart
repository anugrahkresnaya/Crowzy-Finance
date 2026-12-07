import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/models/ai_correction_intent.dart';
import '../../../data/models/ai_transaction_suggestion.dart';
import '../../../data/models/chat_message.dart';
import '../../../data/models/chat_reply.dart';
import '../../../data/models/passive_insight.dart';

class AiParseException implements Exception {
  const AiParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AiAnalyzerRepository {
  AiAnalyzerRepository(this._client);

  final SupabaseClient _client;

  Future<AiTransactionSuggestion> parseTransactionText(String text) async {
    final response = await _client.functions.invoke(
      'parse-transaction',
      body: {
        'text': text,
        'clientNow': DateTime.now().toIso8601String(),
      },
    );

    final data = response.data;
    if (data is! Map || data['ok'] != true) {
      final message = data is Map ? data['error'] as String? : null;
      throw AiParseException(message ?? 'Could not parse that transaction.');
    }

    return AiTransactionSuggestion.fromJson(
      Map<String, dynamic>.from(data['suggestion'] as Map),
    );
  }

  /// The body of a `chat-qa` request. Kept apart so it can be tested without a
  /// network.
  static Map<String, dynamic> chatRequestBody({
    required List<ChatMessage> history,
    required Map<String, dynamic> context,
    required AiQuestionKind kind,
    List<Map<String, dynamic>> toolTurns = const [],
    bool finalRound = false,
    DateTime? now,
  }) {
    return {
      'messages': [
        for (final m in history)
          if (!m.isError) {'role': m.role.name, 'content': m.content},
      ],
      'context': context,
      'clientNow': (now ?? DateTime.now()).toIso8601String(),
      'mode': kind.name,
      if (toolTurns.isNotEmpty) 'tool_turns': toolTurns,
      if (finalRound) 'final': true,
    };
  }

  /// Asks the `chat-qa` function. [kind] picks the model and the prompt.
  /// [toolTurns] are the lookups already made for this question (the model's
  /// request and the app's answer to it, in turn); [finalRound] tells the model
  /// it must answer now. Messages that are errors were never said by the
  /// assistant, so they are not sent back.
  Future<ChatReply> askQuestion({
    required List<ChatMessage> history,
    required Map<String, dynamic> context,
    AiQuestionKind kind = AiQuestionKind.facts,
    List<Map<String, dynamic>> toolTurns = const [],
    bool finalRound = false,
  }) async {
    final response = await _client.functions.invoke(
      'chat-qa',
      body: chatRequestBody(
        history: history,
        context: context,
        kind: kind,
        toolTurns: toolTurns,
        finalRound: finalRound,
      ),
    );

    final data = response.data;
    final reply = ChatReply.tryParse(data);
    if (reply == null) {
      final message = data is Map ? data['error'] as String? : null;
      throw AiParseException(message ?? 'Could not answer that.');
    }
    return reply;
  }

  Future<AiCorrectionIntent> parseCorrectionIntent(String text) async {
    final response = await _client.functions.invoke(
      'parse-correction',
      body: {
        'text': text,
        'clientNow': DateTime.now().toIso8601String(),
      },
    );

    final data = response.data;
    if (data is! Map || data['ok'] != true) {
      final message = data is Map ? data['error'] as String? : null;
      throw AiParseException(message ?? 'Could not process that.');
    }

    return AiCorrectionIntent.fromJson(
      Map<String, dynamic>.from(data['intent'] as Map),
    );
  }

  Future<PassiveInsight> getPassiveInsight(Map<String, dynamic> context) async {
    final response = await _client.functions.invoke(
      'passive-insights',
      body: {
        'context': context,
        'clientNow': DateTime.now().toIso8601String(),
      },
    );

    final data = response.data;
    if (data is! Map || data['ok'] != true) {
      final message = data is Map ? data['error'] as String? : null;
      throw AiParseException(message ?? 'Could not generate an insight.');
    }

    return PassiveInsight.fromJson(
      Map<String, dynamic>.from(data['insight'] as Map),
    );
  }
}
