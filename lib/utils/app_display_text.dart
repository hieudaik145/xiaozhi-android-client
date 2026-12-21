/// Display-only migration for app-generated markers saved by older builds.
/// Do not translate arbitrary user/server text or rewrite persisted history.
abstract final class AppDisplayText {
  static const conversationReset = '--- Bắt đầu cuộc trò chuyện mới ---';
  static const imageUploading = '[Đang tải ảnh lên...]';
  // Compatibility identifiers only. These are never emitted as new UI text.
  static const _legacyReset = '--- 开始新对话 ---';
  static const _legacyError = '发生错误:';
  static const _legacyImageUploading = '[图片上传中';

  static bool isConversationReset(String value) =>
      value == conversationReset || value == _legacyReset;

  static bool isGeneratedError(String value) =>
      value.startsWith('Đã xảy ra lỗi:') || value.startsWith(_legacyError);

  static bool isImageUploadPlaceholder(String value) =>
      value.startsWith('[Đang tải ảnh lên') ||
      value.startsWith(_legacyImageUploading);

  static String systemMessage(String value) =>
      isConversationReset(value) ? conversationReset : value;

  static String imagePlaceholder(String value) =>
      isImageUploadPlaceholder(value) ? imageUploading : value;
}
