import 'package:flutter/material.dart';
import 'models/chat_message.dart';

class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key});

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();

  final List<ChatMessage> _messages = [];
  bool _isResponding = false;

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

  void _handleSubmitted() {
    final text = _textController.text.trim();
    if (text.isEmpty || _isResponding) return;

    final userMessage = ChatMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: text,
      sender: MessageSender.user,
      timestamp: DateTime.now(),
    );

    setState(() {
      _messages.add(userMessage);
      _isResponding = true;
    });

    _textController.clear();
    _scrollToBottom();

    // Trigger mock assistant response
    _generateMockAssistantResponse(text);
  }

  /// Modular hook where future Hybrid RAG / LLM implementation will connect.
  Future<void> _generateMockAssistantResponse(String query) async {
    // Simulate brief processing delay
    await Future.delayed(const Duration(milliseconds: 600));

    if (!mounted) return;

    final assistantMessage = ChatMessage(
      id: (DateTime.now().millisecondsSinceEpoch + 1).toString(),
      text: 'AI assistant integration will be connected here.',
      sender: MessageSender.assistant,
      timestamp: DateTime.now(),
    );

    setState(() {
      _messages.add(assistantMessage);
      _isResponding = false;
    });

    _scrollToBottom();
  }

  void _clearChat() {
    if (_messages.isEmpty) return;
    setState(() {
      _messages.clear();
      _isResponding = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text(
          'Assistant',
          style: TextStyle(
            color: Color(0xFF27421D),
            fontWeight: FontWeight.bold,
            fontSize: 22,
          ),
        ),
        centerTitle: true,
        actions: [
          if (_messages.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 16.0),
              child: IconButton(
                icon: const Icon(
                  Icons.delete_outline,
                  color: Color(0xFF27421D),
                ),
                tooltip: 'Clear conversation',
                onPressed: _clearChat,
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Messages Area or Empty State
            Expanded(
              child: _messages.isEmpty
                  ? _buildEmptyState()
                  : _buildMessageList(),
            ),

            // Typing / Responding indicator
            if (_isResponding) _buildTypingIndicator(),

            // Chat Input Bar
            _buildInputBar(),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Robot Icon Badge matching design screenshot
            Container(
              width: 100,
              height: 100,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFDCE9C7), // Light green circle
              ),
              child: const Center(
                child: Icon(
                  Icons.smart_toy_outlined,
                  size: 52,
                  color: Color(0xFF27421D),
                ),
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
              'Ask about your crop, disease, pest or field.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: Color(0xFF5A7250)),
            ),
            const SizedBox(height: 28),

            // Suggested Question Chips matching design screenshot
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    _textController.text = 'What is this disease?';
                    _handleSubmitted();
                  },
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFFAFCF5),
                    foregroundColor: const Color(0xFF27421D),
                    side: const BorderSide(
                      color: Color(0xFFD2DEC0),
                      width: 1.5,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  icon: const Icon(
                    Icons.help_outline,
                    size: 16,
                    color: Color(0xFF27421D),
                  ),
                  label: const Text(
                    'What is this disease?',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () {
                    _textController.text = 'Soybean crop advice';
                    _handleSubmitted();
                  },
                  style: OutlinedButton.styleFrom(
                    backgroundColor: const Color(0xFFFAFCF5),
                    foregroundColor: const Color(0xFF27421D),
                    side: const BorderSide(
                      color: Color(0xFFD2DEC0),
                      width: 1.5,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  icon: const Icon(
                    Icons.eco_outlined,
                    size: 16,
                    color: Color(0xFF27421D),
                  ),
                  label: const Text(
                    'Soybean crop advice',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageList() {
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
      itemCount: _messages.length,
      itemBuilder: (context, index) {
        final message = _messages[index];
        final isUser = message.sender == MessageSender.user;
        return _buildMessageBubble(message, isUser);
      },
    );
  }

  Widget _buildMessageBubble(ChatMessage message, bool isUser) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Row(
        mainAxisAlignment: isUser
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isUser) ...[
            CircleAvatar(
              radius: 16,
              backgroundColor: const Color(0xFFDCE9C7),
              child: const Icon(
                Icons.smart_toy_outlined,
                size: 18,
                color: Color(0xFF27421D),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 12.0,
              ),
              decoration: BoxDecoration(
                color: isUser
                    ? const Color(0xFF27421D)
                    : const Color(0xFFEAF1DB),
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
                  height: 1.35,
                  color: isUser ? Colors.white : const Color(0xFF27421D),
                ),
              ),
            ),
          ),
          if (isUser) ...[
            const SizedBox(width: 8),
            CircleAvatar(
              radius: 16,
              backgroundColor: const Color(0xFFDCE9C7),
              child: const Icon(
                Icons.person,
                size: 18,
                color: Color(0xFF27421D),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTypingIndicator() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 6.0),
      child: Row(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: const Color(0xFFDCE9C7),
            child: const Icon(
              Icons.smart_toy_outlined,
              size: 14,
              color: Color(0xFF27421D),
            ),
          ),
          SizedBox(width: 8),
          Container(
            padding: EdgeInsets.symmetric(horizontal: 14.0, vertical: 8.0),
            decoration: BoxDecoration(
              color: Color(0xFFEAF1DB),
              borderRadius: BorderRadius.all(Radius.circular(16)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFF27421D),
                  ),
                ),
                SizedBox(width: 8),
                Text(
                  'Assistant is thinking...',
                  style: TextStyle(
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

  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
      color: Colors.transparent,
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFFFAFCF5),
                borderRadius: BorderRadius.circular(28.0),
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
                  hintText: 'Ask a question...',
                  hintStyle: TextStyle(color: Color(0xFF7C946D), fontSize: 14),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 20.0,
                    vertical: 12.0,
                  ),
                  border: InputBorder.none,
                ),
                onSubmitted: (_) => _handleSubmitted(),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFF27421D), // Dark green circular send button
            ),
            child: IconButton(
              onPressed: _isResponding ? null : _handleSubmitted,
              icon: Transform.rotate(
                angle: -0.2, // Slight tilt matching design send arrow
                child: const Icon(
                  Icons.send_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              tooltip: 'Send message',
            ),
          ),
        ],
      ),
    );
  }
}
