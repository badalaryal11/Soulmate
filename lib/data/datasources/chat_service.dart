import 'dart:convert';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:google_generative_ai/google_generative_ai.dart';

import 'package:connectivity_plus/connectivity_plus.dart';
import '../../core/constants/stickers.dart';

import '../../core/utils/rate_limiter.dart';

class ChatService {
  static const String _geminiModelName = 'gemini-2.5-flash';

  // Shared HTTP client for connection reuse
  static final http.Client _client = http.Client();

  // Cached instances to avoid re-creation on every call
  static GenerativeModel? _geminiModel;
  static final Connectivity _connectivity = Connectivity();

  // API tokens loaded from .env
  static String get _hfApiToken => dotenv.env['HF_API_TOKEN'] ?? '';
  static String get _groqApiToken => dotenv.env['GROQ_API_KEY'] ?? '';
  static String get _geminiApiToken => dotenv.env['GEMINI_API_KEY'] ?? '';

  /// Gemini API keys issued by Google AI Studio always start with 'AIza'.
  /// Any other format is treated as misconfigured and skipped immediately.
  static bool get _isValidGeminiKey =>
      _geminiApiToken.isNotEmpty && _geminiApiToken.startsWith('AIza');

  // Provider configurations — Groq is listed first as the primary fallback
  // because it is the most reliable REST provider and its key format is valid.
  static List<Map<String, dynamic>> get _providers => [
    {
      'name': 'Groq',
      'url': 'https://api.groq.com/openai/v1/chat/completions',
      'token': _groqApiToken,
      'models': [
        'llama-3.3-70b-versatile',
        'llama-3.1-8b-instant',
        'gemma2-9b-it',
      ],
    },
    {
      'name': 'HuggingFace',
      'url': 'https://router.huggingface.co/v1/chat/completions',
      'token': _hfApiToken,
      'models': [
        'meta-llama/Llama-3.3-70B-Instruct',
        'meta-llama/Llama-3.1-8B-Instruct',
      ],
    },
  ];

  Future<String> sendMessage(List<Map<String, String>> initialMessages) async {
    // Check connectivity
    final connectivityResult = await _connectivity.checkConnectivity();
    if (connectivityResult.contains(ConnectivityResult.none)) {
      throw const AiServiceException(
        userMessage: 'No internet connection. Check your connection and try again.',
        diagnostic: 'Device reported no network connection.',
      );
    }

    // Rate limit AI requests to prevent spam (max 1 per 2 seconds, burst up to 3)
    if (!RateLimiter.check(
      'chat_ai_generation',
      const Duration(seconds: 2),
      maxBurst: 3,
    )) {
      throw Exception("RATE_LIMIT");
    }

    final StringBuffer errorLog = StringBuffer();

    // Prepare message history
    final List<Map<String, String>> messages = List<Map<String, String>>.from(
      initialMessages,
    );

    // Optimize token usage: Intercept sticker indices and replace them with the actual vision description inline.
    // This avoids needing to send the entire mapping dictionary in every system prompt.
    for (var msg in messages) {
      if (msg['content'] != null &&
          msg['content']!.contains('[USER_STICKER:')) {
        final regex = RegExp(r'\[USER_STICKER:(\d+)\]');
        msg['content'] = msg['content']!.replaceAllMapped(regex, (match) {
          final indexStr = match.group(1);
          if (indexStr != null) {
            final index = int.tryParse(indexStr);
            if (index != null &&
                index >= 0 &&
                index < Stickers.stickerData.length) {
              final desc = Stickers.stickerData[index]['desc'];
              return '[User sent a sticker image showing: $desc]';
            }
          }
          return '[User sent a sticker]';
        });
      }
    }

    // Gemini is the primary provider. Gemma models are not served by the
    // Gemini Developer API, so using a Gemini model here avoids a guaranteed
    // model-not-found error.
    // Keys must start with 'AIza'; anything else is skipped immediately.
    if (_isValidGeminiKey) {
      if (kDebugMode) {
        debugPrint('[Gemini] Attempting model: $_geminiModelName');
      }
      try {
        _geminiModel ??= GenerativeModel(
          model: _geminiModelName,
          apiKey: _geminiApiToken,
        );
        final model = _geminiModel!;

        List<Content> geminiHistory = [];
        String? lastRole;
        for (var msg in messages) {
          if (msg['role'] == 'system') continue;

          final role = msg['role'] == 'assistant' ? 'model' : 'user';
          final contentText = msg['content'] ?? '';
          
          if (lastRole == role && geminiHistory.isNotEmpty) {
             // Collapse consecutive messages from the same role
             final lastContent = geminiHistory.last;
             final oldText = (lastContent.parts.first as TextPart).text;
             geminiHistory[geminiHistory.length - 1] = Content(role, [TextPart("$oldText\n\n$contentText")]);
          } else {
             geminiHistory.add(Content(role, [TextPart(contentText)]));
             lastRole = role;
          }
        }

        // Add system instructions explicitly if supported, or just inject at start
        // To be safe and compatible with older gemini implementations, we'll prepend system prompt to the user's first message
        final systemIndex = messages.indexWhere((m) => m['role'] == 'system');
        if (systemIndex != -1 && geminiHistory.isNotEmpty) {
          final systemPrompt = messages[systemIndex]['content'] ?? '';
          if (systemPrompt.isNotEmpty) {
            final firstUserMsg = geminiHistory.firstWhere(
              (c) => c.role == 'user',
              orElse: () => geminiHistory.first,
            );
            if (firstUserMsg.parts.isNotEmpty) {
              final oldText = (firstUserMsg.parts.first as TextPart).text;
              firstUserMsg.parts[0] = TextPart(
                "System Instruction: $systemPrompt\n\nUser: $oldText",
              );
            } else {
              geminiHistory.insert(
                0,
                Content('user', [
                  TextPart("System Instruction: $systemPrompt"),
                ]),
              );
            }
          }
        }

        // Separate the last message as the actual prompt, and rest as history for startChat
        if (geminiHistory.isNotEmpty) {
          final currentMsg = geminiHistory.removeLast();
          final chat = model.startChat(history: geminiHistory);

          final response = await chat
              .sendMessage(currentMsg)
              .timeout(const Duration(seconds: 30));
          if (response.text != null && response.text!.isNotEmpty) {
            return response.text!.trim();
          }
        }
      } catch (e) {
        // Clear cached model so it is recreated (e.g. after an API key update)
        _geminiModel = null;
        if (kDebugMode) debugPrint('[Gemini] Chat service error: $e');
        errorLog.writeln('Gemini: $e');
      }
    } else {
      final reason = _geminiApiToken.isEmpty
          ? 'no API token configured'
          : 'invalid key format (must start with "AIza") — get a new key from aistudio.google.com';
      if (kDebugMode) debugPrint('Skipping Gemini: $reason');
      errorLog.writeln('Gemini: $reason');
    }

    // Try other providers and models in order if Gemini fails or is not configured
    for (final provider in _providers) {
      final String providerName = provider['name'];
      final String url = provider['url'];
      final String token = provider['token'];
      final List<String> models = List<String>.from(provider['models']);

      // Skip provider if no token is configured
      if (token.isEmpty) {
        if (kDebugMode) debugPrint("Skipping $providerName: No API token configured.");
        errorLog.writeln("$providerName: Skipped (no API token)");
        continue;
      }

      for (final modelId in models) {
        try {
          if (kDebugMode) debugPrint("[$providerName] Attempting model: $modelId");

          final response = await _client
              .post(
                Uri.parse(url),
                headers: {
                  'Authorization': 'Bearer $token',
                  'Content-Type': 'application/json',
                },
                body: jsonEncode({
                  'model': modelId,
                  'messages': messages,
                  'max_tokens': 500,
                  'temperature': 0.7,
                  'stream': false,
                }),
              )
              .timeout(const Duration(seconds: 30));

          if (kDebugMode) {
            debugPrint(
            "[$providerName] Response Status ($modelId): ${response.statusCode}",
          );
          }

          if (response.statusCode == 200) {
            final Map<String, dynamic> result = jsonDecode(response.body);
            if (result['choices'] != null &&
                result['choices'].isNotEmpty &&
                result['choices'][0]['message'] != null) {
              return result['choices'][0]['message']['content']
                  .toString()
                  .trim();
            }
          }

          // Never pass a provider response body to the chat UI. It can be
          // long, technical, and may contain account or billing details.
          String errorMsg;
          if (response.statusCode == 503) {
            errorMsg = '503 service unavailable';
          } else if (response.statusCode == 401) {
            errorMsg = '401 unauthorized';
            errorLog.writeln("$providerName/$modelId: $errorMsg");
            break; // Skip remaining models for this provider
          } else {
            errorMsg = '${response.statusCode} request failed';
          }

          errorLog.writeln("$providerName/$modelId: $errorMsg");
          if (kDebugMode) {
            debugPrint(
            "[$providerName] Model $modelId failed: $errorMsg. Trying next...",
          );
          }

          // Credits and rate limits apply to the entire provider account, not
          // one model. Retrying every model only makes the failure slower.
          if (response.statusCode == 402 || response.statusCode == 429) {
            break;
          }
        } catch (e) {
          if (kDebugMode) debugPrint('[$providerName] Chat Service Error ($modelId): $e');
          errorLog.writeln('$providerName/$modelId: ${_safeExceptionName(e)}');
        }
      }
    }

    // The diagnostic is retained for debug logging only. Returning it used to
    // save the full provider error dump as an AI message in the conversation.
    final diagnostic = errorLog.toString().trim();
    if (kDebugMode) debugPrint('AI providers unavailable: $diagnostic');
    throw AiServiceException(
      userMessage:
          'I’m temporarily unable to reply. Please try again in a moment.',
      diagnostic: diagnostic,
    );
  }

  static String _safeExceptionName(Object error) =>
      error.runtimeType.toString();

  /// Close the shared HTTP client to free connection pool resources.
  /// After calling this, a new [ChatService] instance must be created
  /// before making further requests.
  static void dispose() {
    _client.close();
    _geminiModel = null;
  }
}

/// An AI failure whose display message is safe to show in a conversation.
/// Provider diagnostics must remain out of the chat transcript.
class AiServiceException implements Exception {
  const AiServiceException({
    required this.userMessage,
    required this.diagnostic,
  });

  final String userMessage;
  final String diagnostic;

  @override
  String toString() => userMessage;
}
