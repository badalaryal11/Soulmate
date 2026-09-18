import '../repositories/chat_repository.dart';

class ReportMessageUseCase {
  final ChatRepository _repository;

  ReportMessageUseCase(this._repository);

  Future<void> call({
    required String chatId,
    required String messageId,
    required String reporterId,
    required String reportedUserId,
    required String reason,
    required String messageText,
  }) async {
    return await _repository.reportMessage(
      chatId: chatId,
      messageId: messageId,
      reporterId: reporterId,
      reportedUserId: reportedUserId,
      reason: reason,
      messageText: messageText,
    );
  }
}
