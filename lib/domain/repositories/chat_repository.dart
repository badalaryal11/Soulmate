import '../entities/chat_message.dart';

abstract class ChatRepository {
  Future<List<Map<String, dynamic>>> getActiveChats(String userId);
  Future<List<ChatMessage>> getMessageHistory(String chatId, {int limit = 10});
  Future<Stream<List<ChatMessage>>> getChatStream(String chatId);
  Future<Stream<Map<String, dynamic>?>> getChatMetadataStream(String chatId);
  Future<void> sendMessage(String chatId, ChatMessage message);
  Future<void> updateGameMessage(
    String chatId,
    String messageId,
    Map<String, dynamic> gameData,
  );
  Future<void> initializeChat(String userId1, String userId2);
  Future<String> getChatId(String userId1, String userId2);
  Future<void> deleteChat(String chatId);
  Future<void> markMessagesAsRead(String chatId, String currentUserId);
  Future<void> reportMessage({
    required String chatId,
    required String messageId,
    required String reporterId,
    required String reportedUserId,
    required String reason,
    required String messageText,
  });
}
