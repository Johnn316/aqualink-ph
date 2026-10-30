import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/features/customer_portal/widgets/customer_faq_sheet.dart';

class CustomerMessagesScreen extends StatefulWidget {
  static String _pendingDraft = '';

  /// Queue a draft message to be pre-filled the next time the screen is shown.
  static void enqueueDraft(String text) => _pendingDraft = text;

  const CustomerMessagesScreen({super.key});
  @override
  State<CustomerMessagesScreen> createState() => _CustomerMessagesScreenState();
}

class _CustomerMessagesScreenState extends State<CustomerMessagesScreen> {
  final _ctrl       = TextEditingController();
  final _scrollCtrl = ScrollController();

  String? _uid;
  String  _customerName = '';
  bool    _ready        = false;
  bool    _sending      = false;
  int     _prevCount    = 0;
  Stream<QuerySnapshot>? _messagesStream;
  late final Stream<Map<String, dynamic>> _faqStream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _faqStream = FirestoreService.streamFaq().map(
      (snapshot) => snapshot.data() as Map<String, dynamic>? ?? const {},
    );
    _init();
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _ctrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _init() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final snap = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .get();
    final name = (snap.data()?['name'] as String?) ?? '';
    if (mounted) {
      setState(() {
        _uid            = user.uid;
        _messagesStream = FirestoreService.streamMessages(user.uid);
        _customerName   = name.isNotEmpty ? name : (user.email ?? 'Customer');
        _ready          = true;
      });
    }
    await FirestoreService.markConversationRead(user.uid, 'customer');
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _uid == null || _sending) return;
    setState(() => _sending = true);
    _ctrl.clear();
    try {
      await FirestoreService.sendMessage(
        customerId:   _uid!,
        customerName: _customerName,
        text:         text,
        senderRole:   'customer',
        senderName:   _customerName,
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _formatTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1)  return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours   < 24) {
      final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
      final m = dt.minute.toString().padLeft(2, '0');
      return '$h:$m ${dt.hour >= 12 ? 'PM' : 'AM'}';
    }
    const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                 'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${mo[dt.month - 1]} ${dt.day}';
  }

  @override
  Widget build(BuildContext context) {
    // Apply a draft queued by the over-limit dialog before navigating here.
    if (CustomerMessagesScreen._pendingDraft.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _ctrl.text.isEmpty) {
          setState(() {
            _ctrl.text = CustomerMessagesScreen._pendingDraft;
            CustomerMessagesScreen._pendingDraft = '';
            _ctrl.selection = TextSelection.fromPosition(
                TextPosition(offset: _ctrl.text.length));
          });
        }
      });
    }

    if (!_ready) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: Center(child: CircularProgressIndicator(color: AppColors.accent)),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(children: [
        // ── Header ────────────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.5)),
          ),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [AppColors.accent, AppColors.accent2],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.support_agent_rounded,
                  color: Colors.white, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('AquaLink Support',
                      style: TextStyle(
                          color: AppColors.text,
                          fontSize: 15,
                          fontWeight: FontWeight.bold)),
                  Row(children: [
                    Container(
                      width: 7, height: 7,
                      decoration: BoxDecoration(
                        color: AppColors.accent2,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        'We usually reply within a few minutes',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppColors.muted, fontSize: 11),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
            const SizedBox(width: 8),
            CustomerFaqButton(faqStream: _faqStream),
          ]),
        ),

        // ── Messages ──────────────────────────────────────────────────────
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: _messagesStream!,
            builder: (ctx, snap) {
              if (snap.connectionState == ConnectionState.waiting &&
                  !snap.hasData) {
                return Center(
                    child: CircularProgressIndicator(
                        color: AppColors.accent));
              }
              final docs = snap.data?.docs ?? [];

              if (docs.length != _prevCount) {
                _prevCount = docs.length;
                _scrollToBottom();
              }

              if (docs.isEmpty) {
                return Center(
                  child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                    Icon(Icons.chat_bubble_outline_rounded,
                        size: 52,
                        color: AppColors.muted.withValues(alpha: 0.25)),
                    const SizedBox(height: 14),
                    Text('No messages yet',
                        style: TextStyle(
                            color: AppColors.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text(
                        'Send a message to start the conversation\n'
                        'with the AquaLink team.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: AppColors.muted, fontSize: 13)),
                  ]),
                );
              }

              return ListView.builder(
                controller: _scrollCtrl,
                padding: const EdgeInsets.symmetric(
                    horizontal: 16, vertical: 14),
                itemCount: docs.length,
                itemBuilder: (ctx, i) {
                  final data =
                      docs[i].data() as Map<String, dynamic>;
                  final isMe     = data['senderRole'] == 'customer';
                  final text     = data['text'] as String? ?? '';
                  final at       =
                      (data['at'] as Timestamp?)?.toDate();
                  return _Bubble(
                      text: text, isMe: isMe, at: at,
                      timeLabel: at != null ? _formatTime(at) : null);
                },
              );
            },
          ),
        ),

        // ── Input bar ────────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border(
                top: BorderSide(color: AppColors.border, width: 0.5)),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end,
              children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                maxLines: 5,
                minLines: 1,
                maxLength: 500,
                style: TextStyle(fontSize: 14, color: AppColors.text),
                decoration: InputDecoration(
                  hintText: 'Type a message…',
                  counterText: '',
                  hintStyle: TextStyle(
                      color: AppColors.muted, fontSize: 13),
                  filled: true,
                  fillColor: AppColors.surface2,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 11),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide:
                        BorderSide(color: AppColors.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide(
                        color: AppColors.accent, width: 1.5),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: _sending ? null : _send,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppColors.accent, AppColors.accent2],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color:
                          AppColors.accent.withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: _sending
                    ? const Center(
                        child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white)))
                    : const Icon(Icons.send_rounded,
                        color: Colors.white, size: 19),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

// ── Chat bubble ──────────────────────────────────────────────────────────────

class _Bubble extends StatelessWidget {
  final String  text;
  final bool    isMe;
  final DateTime? at;
  final String? timeLabel;

  const _Bubble({
    required this.text,
    required this.isMe,
    this.at,
    this.timeLabel,
  });

  @override
  Widget build(BuildContext context) {
    final maxW = MediaQuery.of(context).size.width * 0.72;
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: maxW),
        margin: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!isMe)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 2),
                child: Text('AquaLink',
                    style: TextStyle(
                        fontSize: 10,
                        color: AppColors.accent,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4)),
              ),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isMe ? AppColors.accent : AppColors.surface2,
                borderRadius: BorderRadius.only(
                  topLeft:     const Radius.circular(18),
                  topRight:    const Radius.circular(18),
                  bottomLeft:  Radius.circular(isMe ? 18 : 4),
                  bottomRight: Radius.circular(isMe ? 4 : 18),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Text(text,
                  style: TextStyle(
                    fontSize: 14,
                    color: isMe ? AppColors.onAccent : AppColors.text,
                    height: 1.45,
                  )),
            ),
            if (timeLabel != null)
              Padding(
                padding:
                    const EdgeInsets.only(top: 3, left: 4, right: 4),
                child: Text(timeLabel!,
                    style: TextStyle(
                        fontSize: 10, color: AppColors.muted)),
              ),
          ],
        ),
      ),
    );
  }
}
