import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/widgets/page_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/constants/app_colors.dart';
import 'package:flutter_application_1/core/constants/app_text_styles.dart';
import 'package:flutter_application_1/core/services/firestore_service.dart';
import 'package:flutter_application_1/core/services/new_inbox_service.dart';
import 'package:flutter_application_1/core/utils/errors.dart';
import 'package:flutter_application_1/core/utils/staff_message.dart';
import 'package:flutter_application_1/features/customers/models/customer_model.dart';

// Quick-reply templates — tap fills the input (staff can edit before sending).
// {firstName} is replaced by the customer's first name at fill time.
const _kQuickReplies = [
  (label: 'On the way 🚚',  text: 'Hi {firstName}, your AquaLink order is on its way! 🚚 We\'ll be with you shortly.'),
  (label: 'Delivered 💧',   text: 'Hi {firstName}, your AquaLink order has been delivered. Thank you for choosing us! 💧'),
  (label: 'Payment received ✓', text: 'Hi {firstName}, we\'ve received your payment. Thank you for settling promptly! ✓'),
  (label: 'Payment pending', text: 'Hi {firstName}, your order has been delivered but payment is still outstanding. Please settle at your earliest convenience — thank you for understanding!'),
];

// ═══════════════════════════════════════════════════════════════════════════
// Staff Conversations Screen
// ═══════════════════════════════════════════════════════════════════════════

class StaffConversationsScreen extends StatefulWidget {
  final String role;
  const StaffConversationsScreen({super.key, this.role = 'admin'});

  // ── Deep-link from inbox toast ──────────────────────────────────────────
  static String? _pendingOpenId;
  static String? _pendingOpenName;

  /// Called by MainLayout when the user taps "View" on an inbox toast.
  /// The next build of this screen will open that conversation.
  static void requestOpen(String customerId, String name) {
    _pendingOpenId   = customerId;
    _pendingOpenName = name;
  }

  @override
  State<StaffConversationsScreen> createState() =>
      _StaffConversationsScreenState();
}

class _StaffConversationsScreenState
    extends State<StaffConversationsScreen> {
  String? _openId;
  String  _openName = '';
  late final Stream<QuerySnapshot> _conversationsStream;
  // Conversation list: 10 per page (live — newest message first).
  final _convPager = LocalPager<QueryDocumentSnapshot>(pageSize: 10);
  Map<String, String> _contactMap = {};
  StreamSubscription<QuerySnapshot>? _customerSub;

  @override
  void initState() {
    super.initState();
    _conversationsStream = FirestoreService.streamConversations();
    _customerSub = FirestoreService.streamCustomers().listen((snap) {
      if (mounted) {
        setState(() {
          _contactMap = {
            for (final d in snap.docs)
              d.id: ((d.data() as Map<String, dynamic>)['contact'] as String?
                  ?? ''),
          };
        });
      }
    });
  }

  @override
  void dispose() {
    _customerSub?.cancel();
    super.dispose();
  }

  void _openConversation(String customerId, String customerName) {
    NewInboxService.instance.markRead(customerId);
    setState(() {
      _openId   = customerId;
      _openName = customerName;
    });
  }

  void _closeConversation() => setState(() => _openId = null);

  @override
  Widget build(BuildContext context) {
    // Handle deep-link open request from inbox toast.
    if (StaffConversationsScreen._pendingOpenId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final cid  = StaffConversationsScreen._pendingOpenId;
        final name = StaffConversationsScreen._pendingOpenName;
        if (cid == null) return;
        StaffConversationsScreen._pendingOpenId   = null;
        StaffConversationsScreen._pendingOpenName = null;
        _openConversation(cid, name ?? 'Customer');
      });
    }

    final isDesktop = MediaQuery.of(context).size.width >= 768;

    if (isDesktop) {
      // ── Desktop: side-by-side list + chat ─────────────────────────────
      return Row(children: [
        SizedBox(
          width: 300,
          child: _ConversationList(
            selectedId:  _openId,
            onSelect:    _openConversation,
            stream:      _conversationsStream,
            contactMap:  _contactMap,
            pager:       _convPager,
          ),
        ),
        VerticalDivider(
            width: 1,
            thickness: 1,
            color: AppColors.border),
        Expanded(
          child: _openId == null
              ? _EmptyState()
              : _StaffChatPanel(
                  key:          ValueKey(_openId),
                  customerId:   _openId!,
                  customerName: _openName,
                  role:         widget.role,
                ),
        ),
      ]);
    }

    // ── Mobile: list or chat ───────────────────────────────────────────
    if (_openId != null) {
      return _StaffChatPanel(
        key:          ValueKey(_openId),
        customerId:   _openId!,
        customerName: _openName,
        role:         widget.role,
        onBack:       _closeConversation,
      );
    }
    return _ConversationList(
      selectedId:  null,
      onSelect:    _openConversation,
      stream:      _conversationsStream,
      contactMap:  _contactMap,
      pager:       _convPager,
    );
  }
}

// ── Empty state (desktop, nothing selected) ──────────────────────────────────

class _EmptyState extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: AppColors.accent.withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.chat_bubble_outline_rounded,
                size: 40, color: AppColors.accent.withValues(alpha: 0.5)),
          ),
          const SizedBox(height: 16),
          Text('Select a conversation',
              style: TextStyle(
                  color: AppColors.text,
                  fontSize: 15,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text('Customer messages will appear here.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
        ]),
      );
}

// ═══════════════════════════════════════════════════════════════════════════
// Conversation List
// ═══════════════════════════════════════════════════════════════════════════

class _ConversationList extends StatelessWidget {
  final String? selectedId;
  final void Function(String id, String name) onSelect;
  final Stream<QuerySnapshot> stream;
  final Map<String, String> contactMap;
  final LocalPager<QueryDocumentSnapshot> pager;

  const _ConversationList({
    required this.selectedId,
    required this.onSelect,
    required this.stream,
    required this.pager,
    this.contactMap = const {},
  });

  String _relTime(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1)  return 'Now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours   < 24) return '${diff.inHours}h';
    const mo = ['Jan','Feb','Mar','Apr','May','Jun',
                 'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${mo[dt.month - 1]} ${dt.day}';
  }

  String _initials(String name) {
    final parts = name.trim().split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return parts.isNotEmpty ? parts.first[0].toUpperCase() : '?';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      child: Column(children: [
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          decoration: BoxDecoration(
            border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.5)),
          ),
          child: Row(children: [
            Icon(Icons.inbox_rounded, color: AppColors.accent, size: 20),
            const SizedBox(width: 10),
            Text('Customer Inbox',
                style: TextStyle(
                    color: AppColors.text,
                    fontSize: 15,
                    fontWeight: FontWeight.bold)),
          ]),
        ),

        // List
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: stream,
            builder: (ctx, snap) {
              if (snap.connectionState == ConnectionState.waiting &&
                  !snap.hasData) {
                return Center(
                    child: CircularProgressIndicator(
                        color: AppColors.accent));
              }
              final docs = snap.data?.docs ?? [];
              if (docs.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                      Icon(Icons.mark_chat_unread_outlined,
                          size: 40,
                          color:
                              AppColors.muted.withValues(alpha: 0.25)),
                      const SizedBox(height: 12),
                      Text('No messages yet',
                          style: TextStyle(
                              color: AppColors.muted, fontSize: 13)),
                    ]),
                  ),
                );
              }
              final isPhone = MediaQuery.sizeOf(context).width < 600;
              // Build name-frequency map for same-name disambiguation on phone
              final nameCounts = <String, int>{};
              if (isPhone) {
                for (final d in docs) {
                  final n = (d.data() as Map<String, dynamic>)['customerName'] as String? ?? 'Unknown';
                  nameCounts[n] = (nameCounts[n] ?? 0) + 1;
                }
              }

              pager.setItems(docs);
              return ListenableBuilder(listenable: pager, builder: (ctx, _) {
                final pageDocs = pager.items;
                return Column(children: [
                Expanded(child: ListView.builder(
                itemCount: pageDocs.length,
                itemBuilder: (ctx, i) {
                  final data =
                      pageDocs[i].data() as Map<String, dynamic>;
                  final cid      = data['customerId']   as String? ?? '';
                  final name     = data['customerName'] as String? ?? 'Unknown';
                  final last     = data['lastMessage']  as String? ?? '';
                  final at       = (data['lastMessageAt'] as Timestamp?)
                      ?.toDate();
                  final unread   =
                      data['unreadByStaff'] as bool? ?? false;
                  final selected = cid == selectedId;

                  // On phone: hide subLine unless two+ rows share this name
                  final showSub = !isPhone || (nameCounts[name] ?? 0) > 1;

                  return _ConversationTile(
                    initials:  _initials(name),
                    name:      name,
                    subLine:   showSub
                        ? CustomerModel.subLine(cid, contactMap[cid] ?? '')
                        : '',
                    preview:   last,
                    timeLabel: at != null ? _relTime(at) : '',
                    unread:    unread,
                    selected:  selected,
                    onTap:     () => onSelect(cid, name),
                  );
                },
                )),
                if (pager.pageCount > 1) PageNav(pager: pager, label: 'conversations'),
                ]);
              });
            },
          ),
        ),
      ]),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final String initials;
  final String name;
  final String subLine;
  final String preview;
  final String timeLabel;
  final bool   unread;
  final bool   selected;
  final VoidCallback onTap;

  const _ConversationTile({
    required this.initials,
    required this.name,
    this.subLine = '',
    required this.preview,
    required this.timeLabel,
    required this.unread,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.1)
              : Colors.transparent,
          border: Border(
              bottom: BorderSide(
                  color: AppColors.border.withValues(alpha: 0.5),
                  width: 0.5)),
        ),
        child: Row(children: [
          // Avatar
          Stack(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [AppColors.accent, AppColors.accent2],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(initials,
                    style: TextStyle(
                        color: AppColors.onAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.bold)),
              ),
            ),
            if (unread)
              Positioned(
                right: 0,
                top: 0,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: AppColors.accent2,
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: AppColors.surface, width: 2),
                  ),
                ),
              ),
          ]),

          const SizedBox(width: 12),

          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              Row(children: [
                Expanded(
                  child: Text(name,
                      style: TextStyle(
                          color: AppColors.text,
                          fontSize: 14,
                          fontWeight: unread
                              ? FontWeight.w700
                              : FontWeight.w500),
                      overflow: TextOverflow.ellipsis),
                ),
                Text(timeLabel,
                    style: TextStyle(
                        fontSize: 11,
                        color: unread
                            ? AppColors.accent2
                            : AppColors.muted,
                        fontWeight: unread
                            ? FontWeight.w600
                            : FontWeight.normal)),
              ]),
              if (subLine.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(subLine,
                    style: AppTextStyles.labelMd.copyWith(
                        color: AppColors.text2),
                    overflow: TextOverflow.ellipsis),
              ],
              const SizedBox(height: 3),
              Text(preview,
                  style: TextStyle(
                      fontSize: 12,
                      color: unread ? AppColors.text2 : AppColors.muted,
                      fontWeight: unread
                          ? FontWeight.w500
                          : FontWeight.normal),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Staff Chat Panel
// ═══════════════════════════════════════════════════════════════════════════

class _StaffChatPanel extends StatefulWidget {
  final String       customerId;
  final String       customerName;
  final String       role;
  final VoidCallback? onBack;

  const _StaffChatPanel({
    super.key,
    required this.customerId,
    required this.customerName,
    required this.role,
    this.onBack,
  });

  @override
  State<_StaffChatPanel> createState() => _StaffChatPanelState();
}

class _StaffChatPanelState extends State<_StaffChatPanel> {
  final _ctrl       = TextEditingController();
  final _scrollCtrl = ScrollController();
  final _composerFocus = FocusNode();

  String _staffName = '';
  bool   _sending   = false;
  int    _prevCount = 0;
  late Stream<QuerySnapshot> _messagesStream;

  @override
  void initState() {
    super.initState();
    themeNotifier.addListener(_onTheme);
    _messagesStream = FirestoreService.streamMessages(widget.customerId);
    _initStaff();
    FirestoreService.markConversationRead(widget.customerId, 'staff');
  }

  @override
  void didUpdateWidget(_StaffChatPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.customerId != widget.customerId) {
      _messagesStream = FirestoreService.streamMessages(widget.customerId);
      _prevCount = 0;
      _sending   = false;
      _ctrl.clear();
      FirestoreService.markConversationRead(widget.customerId, 'staff');
    }
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_onTheme);
    _ctrl.dispose();
    _scrollCtrl.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  void _onTheme() => setState(() {});

  Future<void> _initStaff() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    final snap = await FirebaseFirestore.instance
        .collection('users')
        .doc(user.uid)
        .get();
    final name = (snap.data()?['name'] as String?) ?? '';
    if (mounted) {
      setState(() =>
          _staffName = name.isNotEmpty ? name : (user.email ?? 'Staff'));
    }
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (!canSubmitStaffMessage(text, sending: _sending)) return;
    setState(() => _sending = true);
    try {
      final senderRole = staffMessageSenderRole(widget.role);
      await FirestoreService.sendMessage(
        customerId:   widget.customerId,
        customerName: widget.customerName,
        text:         text,
        senderRole:   senderRole,
        senderName:   _staffName.isNotEmpty ? _staffName : widget.role,
      );
      _ctrl.text = staffDraftAfterSend(
        currentDraft: _ctrl.text,
        sentText: text,
        succeeded: true,
      );
      _scrollToBottom();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(friendlyError(error)),
          backgroundColor: AppColors.danger,
        ));
        _composerFocus.requestFocus();
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _fillQuickReply(String template) {
    _ctrl.text = fillStaffQuickReply(template, widget.customerName);
    _ctrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _ctrl.text.length));
    _composerFocus.requestFocus();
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
    return Container(
      color: AppColors.bg,
      child: Column(children: [
        // ── Chat header ────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.5)),
          ),
          child: Row(children: [
            if (widget.onBack != null)
              IconButton(
                icon: Icon(Icons.arrow_back_ios_new_rounded,
                    size: 16, color: AppColors.muted),
                onPressed: widget.onBack,
                visualDensity: VisualDensity.compact,
                tooltip: 'Back',
              ),
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [AppColors.accent, AppColors.accent2],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(
                    widget.customerName.isNotEmpty
                        ? widget.customerName[0].toUpperCase()
                        : '?',
                    style: TextStyle(
                        color: AppColors.onAccent,
                        fontSize: 14,
                        fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(widget.customerName,
                    style: TextStyle(
                        color: AppColors.text,
                        fontSize: 14,
                        fontWeight: FontWeight.bold)),
                Text('Customer',
                    style:
                        TextStyle(color: AppColors.muted, fontSize: 11)),
              ]),
            ),
          ]),
        ),

        // ── Messages ──────────────────────────────────────────────────
        Expanded(
          child: StreamBuilder<QuerySnapshot>(
            stream: _messagesStream,
            builder: (ctx, snap) {
              if (snap.connectionState == ConnectionState.waiting &&
                  !snap.hasData) {
                return Center(
                    child: CircularProgressIndicator(
                        color: AppColors.accent));
              }

              final docs = snap.data?.docs ?? [];

              // Auto-scroll and mark read on new messages
              if (docs.length != _prevCount) {
                _prevCount = docs.length;
                _scrollToBottom();
                FirestoreService.markConversationRead(
                    widget.customerId, 'staff');
              }

              if (docs.isEmpty) {
                return Center(
                  child: Text('No messages yet.',
                      style:
                          TextStyle(color: AppColors.muted, fontSize: 13)),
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
                  final isCustomer =
                      data['senderRole'] == 'customer';
                  final text  = data['text']       as String? ?? '';
                  final by    = data['senderName']  as String? ?? '';
                  final at    =
                      (data['at'] as Timestamp?)?.toDate();
                  return _StaffBubble(
                    text:      text,
                    isCustomer: isCustomer,
                    senderName: isCustomer ? widget.customerName : by,
                    timeLabel:  at != null ? _formatTime(at) : null,
                    maxW: 520,
                  );
                },
              );
            },
          ),
        ),

        // ── Quick-reply chips ─────────────────────────────────────────
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          decoration: BoxDecoration(
            color: AppColors.surface,
            border: Border(
                top: BorderSide(color: AppColors.border, width: 0.5)),
          ),
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text('INSERT QUICK REPLY',
                style: TextStyle(
                    fontSize: 9,
                    color: AppColors.muted,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1)),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _kQuickReplies
                    .map((qr) => Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: GestureDetector(
                            onTap: () => _fillQuickReply(qr.text),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: AppColors.accent
                                    .withValues(alpha: 0.08),
                                border: Border.all(
                                    color: AppColors.accent
                                        .withValues(alpha: 0.25)),
                                borderRadius:
                                    BorderRadius.circular(16),
                              ),
                              child: Text(qr.label,
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: AppColors.accent,
                                      fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ))
                    .toList(),
              ),
            ),
          ]),
        ),

        // ── Input bar ────────────────────────────────────────────────
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
          color: AppColors.surface,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end,
              children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                focusNode: _composerFocus,
                readOnly: _sending,
                maxLines: 5,
                minLines: 1,
                maxLength: 500,
                style: TextStyle(fontSize: 14, color: AppColors.text),
                decoration: InputDecoration(
                  hintText: 'Type a reply…',
                  counterText: '',
                  hintStyle:
                      TextStyle(color: AppColors.muted, fontSize: 13),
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

// ── Staff-side bubble (shows sender label) ───────────────────────────────────

class _StaffBubble extends StatelessWidget {
  final String  text;
  final bool    isCustomer;
  final String  senderName;
  final String? timeLabel;
  final double  maxW;

  const _StaffBubble({
    required this.text,
    required this.isCustomer,
    required this.senderName,
    this.timeLabel,
    this.maxW = 480,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment:
          isCustomer ? Alignment.centerLeft : Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: isCustomer
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.end,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, right: 4, bottom: 2),
                child: Text(
                  isCustomer ? senderName : 'You ($senderName)',
                  style: TextStyle(
                      fontSize: 10,
                      color: isCustomer
                          ? AppColors.muted
                          : AppColors.accent,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.3),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: isCustomer
                      ? AppColors.surface2
                      : AppColors.accent,
                  borderRadius: BorderRadius.only(
                    topLeft:     const Radius.circular(18),
                    topRight:    const Radius.circular(18),
                    bottomLeft:  Radius.circular(isCustomer ? 4 : 18),
                    bottomRight: Radius.circular(isCustomer ? 18 : 4),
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
                      fontSize: 13,
                      color: isCustomer
                          ? AppColors.text
                          : AppColors.onAccent,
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
      ),
    );
  }
}
