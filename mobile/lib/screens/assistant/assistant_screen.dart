import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../services/assistant_service.dart';
import '../../services/llm_service.dart';
import '../../services/ml_inference_service.dart';
import '../../models/prediction_result.dart';
import 'models/chat_message.dart';

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final _textController = TextEditingController();
  final _scrollController = ScrollController();
  final _focusNode = FocusNode();
  final _imagePicker = ImagePicker();

  final List<ChatMessage> _messages = [];
  bool _isResponding = false;
  File? _attachedImage;
  PredictionResult? _pendingMlResult;
  bool _isRunningMl = false;
  String _statusText = 'Assistant is thinking…';

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ── Image Attachment ───────────────────────────────────────────────────────

  Future<void> _pickImage(ImageSource source) async {
    try {
      final picked = await _imagePicker.pickImage(
        source: source,
        imageQuality: 90,
        maxWidth: 1024,
        maxHeight: 1024,
      );
      if (picked == null) return;

      final file = File(picked.path);
      setState(() {
        _attachedImage = file;
        _pendingMlResult = null;
        _isRunningMl = true;
      });

      // Run ML immediately so result is ready when user sends
      try {
        final result = await MLInferenceService().classifyImageFile(file);
        if (mounted) {
          setState(() {
            _pendingMlResult = result;
            _isRunningMl = false;
          });
        }
      } catch (e) {
        if (mounted) setState(() => _isRunningMl = false);
      }
    } catch (e) {
      debugPrint('[AssistantScreen] Image pick error: $e');
    }
  }

  void _showImageSourceDialog() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        margin: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFF3F5EA),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFD2DEC0),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Attach Image',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Color(0xFF27421D),
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFDCE9C7),
                child: Icon(Icons.camera_alt_outlined, color: Color(0xFF27421D)),
              ),
              title: const Text('Take a photo'),
              onTap: () {
                Navigator.pop(ctx);
                _pickImage(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFDCE9C7),
                child: Icon(Icons.photo_library_outlined, color: Color(0xFF27421D)),
              ),
              title: const Text('Choose from gallery'),
              onTap: () {
                Navigator.pop(ctx);
                _pickImage(ImageSource.gallery);
              },
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  void _clearAttachment() {
    setState(() {
      _attachedImage = null;
      _pendingMlResult = null;
      _isRunningMl = false;
    });
  }

  // ── Send Message ───────────────────────────────────────────────────────────

  Future<void> _handleSubmitted() async {
    final text = _textController.text.trim();
    final image = _attachedImage;
    final mlResult = _pendingMlResult;

    if ((text.isEmpty && image == null) || _isResponding) return;

    // Build display text for user bubble
    final displayText = text.isNotEmpty ? text : '(image attached)';

    final userMessage = ChatMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: displayText,
      sender: MessageSender.user,
      timestamp: DateTime.now(),
      imagePath: image?.path,
      mlResult: mlResult,
    );

    setState(() {
      _messages.add(userMessage);
      _isResponding = true;
      _statusText = 'Retrieving agricultural knowledge…';
      _attachedImage = null;
      _pendingMlResult = null;
      _isRunningMl = false;
    });
    _textController.clear();
    _scrollToBottom();

    // Use text or a helpful fallback query
    final query = text.isNotEmpty
        ? text
        : (mlResult != null && mlResult.isValid
            ? 'What should I do about ${mlResult.crop} ${mlResult.condition}?'
            : 'Explain this image diagnosis and what I should do.');

    try {
      // Stage updates for better UX
      await Future.delayed(const Duration(milliseconds: 400));
      if (mounted) setState(() => _statusText = 'Generating answer with Gemma…');

      final response = await AssistantService.instance.respond(
        query: query,
        imageFile: image,
        mlResult: mlResult,
      );

      if (!mounted) return;

      final assistantMessage = ChatMessage(
        id: (DateTime.now().millisecondsSinceEpoch + 1).toString(),
        text: response.text,
        sender: MessageSender.assistant,
        timestamp: response.timestamp,
        ragSources: response.ragSources,
        llmUsed: response.llmUsed,
      );

      setState(() {
        _messages.add(assistantMessage);
        _isResponding = false;
      });
    } catch (e) {
      if (!mounted) return;
      final errorMessage = ChatMessage(
        id: (DateTime.now().millisecondsSinceEpoch + 1).toString(),
        text: 'Something went wrong. Please try again.\n\nError: $e',
        sender: MessageSender.assistant,
        timestamp: DateTime.now(),
      );
      setState(() {
        _messages.add(errorMessage);
        _isResponding = false;
      });
    }

    _scrollToBottom();
  }

  void _clearChat() {
    if (_messages.isEmpty) return;
    setState(() {
      _messages.clear();
      _isResponding = false;
      _attachedImage = null;
      _pendingMlResult = null;
    });
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text(
          'Krishi AI Assistant',
          style: TextStyle(
            color: Color(0xFF27421D),
            fontWeight: FontWeight.bold,
            fontSize: 20,
          ),
        ),
        centerTitle: true,
        actions: [
          if (_messages.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 16.0),
              child: IconButton(
                icon: const Icon(Icons.delete_outline, color: Color(0xFF27421D)),
                tooltip: 'Clear conversation',
                onPressed: _clearChat,
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // LLM status banner
            _buildStatusBanner(),

            Expanded(
              child: _messages.isEmpty ? _buildEmptyState() : _buildMessageList(),
            ),

            if (_isResponding) _buildTypingIndicator(),

            // Image preview strip
            if (_attachedImage != null) _buildImagePreview(),

            _buildInputBar(),
          ],
        ),
      ),
    );
  }

  // ── LLM status banner ─────────────────────────────────────────────────────

  Widget _buildStatusBanner() {
    final llmStatus = LlmService.instance.status;
    if (llmStatus == LlmStatus.unavailable) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        color: const Color(0xFFFFF3CD),
        child: Row(
          children: const [
            Icon(Icons.warning_amber_rounded, size: 14, color: Color(0xFF856404)),
            SizedBox(width: 6),
            Expanded(
              child: Text(
                'Gemma offline — showing RAG knowledge only. Run: ollama serve + ollama pull gemma3:1b',
                style: TextStyle(fontSize: 11, color: Color(0xFF856404)),
              ),
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  // ── Empty state ────────────────────────────────────────────────────────────

  Widget _buildEmptyState() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 100,
              height: 100,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFDCE9C7),
              ),
              child: const Center(
                child: Icon(Icons.smart_toy_outlined, size: 52, color: Color(0xFF27421D)),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Agricultural Assistant',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF27421D),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Ask about your crop, attach a photo,\nor ask about your farm detections.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: Color(0xFF5A7250)),
            ),
            const SizedBox(height: 28),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                _suggestionChip(Icons.help_outline, 'What is this disease?'),
                _suggestionChip(Icons.eco_outlined, 'Soybean crop advice'),
                _suggestionChip(Icons.camera_alt_outlined, 'Analyse my crop photo'),
                _suggestionChip(Icons.cloud_outlined, 'Will today\'s weather affect my crop?'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _suggestionChip(IconData icon, String label) {
    return OutlinedButton.icon(
      onPressed: () {
        _textController.text = label;
        _handleSubmitted();
      },
      style: OutlinedButton.styleFrom(
        backgroundColor: const Color(0xFFFAFCF5),
        foregroundColor: const Color(0xFF27421D),
        side: const BorderSide(color: Color(0xFFD2DEC0), width: 1.5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      icon: Icon(icon, size: 16, color: const Color(0xFF27421D)),
      label: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
    );
  }

  // ── Message list ──────────────────────────────────────────────────────────

  Widget _buildMessageList() {
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: _messages.length,
      itemBuilder: (ctx, i) => _buildMessageBubble(_messages[i]),
    );
  }

  Widget _buildMessageBubble(ChatMessage message) {
    final isUser = message.sender == MessageSender.user;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isUser) ...[
                const CircleAvatar(
                  radius: 16,
                  backgroundColor: Color(0xFFDCE9C7),
                  child: Icon(Icons.smart_toy_outlined, size: 18, color: Color(0xFF27421D)),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Column(
                  crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                  children: [
                    // Attached image preview in bubble
                    if (message.imagePath != null)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(
                          File(message.imagePath!),
                          width: 180,
                          height: 130,
                          fit: BoxFit.cover,
                        ),
                      ),
                    if (message.imagePath != null) const SizedBox(height: 6),

                    // ML result badge
                    if (message.mlResult != null) _buildMlBadge(message.mlResult!),
                    if (message.mlResult != null) const SizedBox(height: 6),

                    // Text bubble
                    if (message.text.isNotEmpty && message.text != '(image attached)')
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: isUser ? const Color(0xFF27421D) : const Color(0xFFEAF1DB),
                          borderRadius: BorderRadius.only(
                            topLeft: const Radius.circular(20),
                            topRight: const Radius.circular(20),
                            bottomLeft: Radius.circular(isUser ? 20 : 4),
                            bottomRight: Radius.circular(isUser ? 4 : 20),
                          ),
                        ),
                        child: Text(
                          message.text,
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.4,
                            color: isUser ? Colors.white : const Color(0xFF27421D),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (isUser) ...[
                const SizedBox(width: 8),
                const CircleAvatar(
                  radius: 16,
                  backgroundColor: Color(0xFFDCE9C7),
                  child: Icon(Icons.person, size: 18, color: Color(0xFF27421D)),
                ),
              ],
            ],
          ),

          // RAG sources footer
          if (!isUser && message.ragSources.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 40, top: 4),
              child: _buildRagSourcesRow(message.ragSources, message.llmUsed),
            ),
        ],
      ),
    );
  }

  Widget _buildMlBadge(PredictionResult result) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: result.statusColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: result.statusColor.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(result.statusIcon, size: 14, color: result.statusColor),
          const SizedBox(width: 4),
          Text(
            result.displayTitle,
            style: TextStyle(
              fontSize: 12,
              color: result.statusColor,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (result.isValid) ...[
            const SizedBox(width: 4),
            Text(
              result.confidencePercentage,
              style: TextStyle(fontSize: 11, color: result.statusColor),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRagSourcesRow(List<String> sources, bool llmUsed) {
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: [
        if (llmUsed)
          _sourceChip('⚡ Gemma', const Color(0xFF4A90D9)),
        ...sources.take(3).map(
          (s) => _sourceChip(s.length > 30 ? '${s.substring(0, 27)}…' : s, const Color(0xFF5A7250)),
        ),
      ],
    );
  }

  Widget _sourceChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(label, style: TextStyle(fontSize: 10, color: color)),
    );
  }

  // ── Typing indicator ───────────────────────────────────────────────────────

  Widget _buildTypingIndicator() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 14,
            backgroundColor: Color(0xFFDCE9C7),
            child: Icon(Icons.smart_toy_outlined, size: 14, color: Color(0xFF27421D)),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFEAF1DB),
              borderRadius: BorderRadius.all(Radius.circular(16)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF27421D)),
                ),
                const SizedBox(width: 8),
                Text(
                  _statusText,
                  style: const TextStyle(
                    color: Color(0xFF38572A),
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Image preview ─────────────────────────────────────────────────────────

  Widget _buildImagePreview() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Stack(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.file(_attachedImage!, width: 60, height: 60, fit: BoxFit.cover),
              ),
              if (_isRunningMl)
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black38,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_isRunningMl)
                  const Text('Running ML analysis…', style: TextStyle(fontSize: 12, color: Color(0xFF5A7250)))
                else if (_pendingMlResult != null)
                  Text(
                    _pendingMlResult!.displayTitle,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _pendingMlResult!.statusColor,
                    ),
                  )
                else
                  const Text('Image ready', style: TextStyle(fontSize: 12, color: Color(0xFF5A7250))),
                const Text('Image attached', style: TextStyle(fontSize: 11, color: Color(0xFF9DB086))),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18, color: Color(0xFF5A7250)),
            onPressed: _clearAttachment,
            tooltip: 'Remove image',
          ),
        ],
      ),
    );
  }

  // ── Input bar ─────────────────────────────────────────────────────────────

  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      color: Colors.transparent,
      child: Row(
        children: [
          // Attachment button
          _buildAttachButton(),
          const SizedBox(width: 8),

          // Text field
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFFAFCF5),
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: const Color(0xFFD2DEC0), width: 1.5),
              ),
              child: TextField(
                controller: _textController,
                focusNode: _focusNode,
                textCapitalization: TextCapitalization.sentences,
                minLines: 1,
                maxLines: 4,
                style: const TextStyle(color: Color(0xFF27421D), fontSize: 15),
                decoration: const InputDecoration(
                  hintText: 'Ask about your crop…',
                  hintStyle: TextStyle(color: Color(0xFF7C946D), fontSize: 14),
                  contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  border: InputBorder.none,
                ),
                onSubmitted: (_) => _handleSubmitted(),
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Send button
          Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFF27421D),
            ),
            child: IconButton(
              onPressed: _isResponding ? null : _handleSubmitted,
              icon: Transform.rotate(
                angle: -0.2,
                child: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
              ),
              tooltip: 'Send',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAttachButton() {
    final hasImage = _attachedImage != null;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: hasImage ? const Color(0xFF27421D) : const Color(0xFFEAF1DB),
        border: Border.all(
          color: hasImage ? const Color(0xFF27421D) : const Color(0xFFD2DEC0),
          width: 1.5,
        ),
      ),
      child: IconButton(
        onPressed: _isResponding ? null : _showImageSourceDialog,
        icon: Icon(
          hasImage ? Icons.image : Icons.attach_file_rounded,
          color: hasImage ? Colors.white : const Color(0xFF27421D),
          size: 20,
        ),
        tooltip: 'Attach image',
      ),
    );
  }
}
