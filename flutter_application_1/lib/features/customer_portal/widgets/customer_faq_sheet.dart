import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class PublishedFaqItem {
  const PublishedFaqItem({required this.question, required this.answer});

  final String question;
  final String answer;
}

List<PublishedFaqItem> publishedFaqItems(Map<String, dynamic> data) {
  final rawItems = data['items'] as List<dynamic>? ?? const [];
  return [
        for (final raw in rawItems)
          if (raw is Map)
            PublishedFaqItem(
              question: (raw['q'] as String? ?? '').trim(),
              answer: (raw['a'] as String? ?? '').trim(),
            ),
      ]
      .where((item) => item.question.isNotEmpty && item.answer.isNotEmpty)
      .toList();
}

String publishedFaqError(Object error) {
  if (error is FirebaseException && error.code == 'permission-denied') {
    return 'FAQs are not available for this account.';
  }
  return 'FAQs could not be loaded. Please try again.';
}

class CustomerFaqButton extends StatelessWidget {
  const CustomerFaqButton({super.key, required this.faqStream});

  final Stream<Map<String, dynamic>> faqStream;

  Future<void> _open(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (context) {
      final colors = Theme.of(context).colorScheme;
      return Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 640,
            maxHeight: MediaQuery.sizeOf(context).height * 0.82,
          ),
          child: Material(
            color: colors.surface,
            clipBehavior: Clip.antiAlias,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            child: SizedBox(
              width: double.infinity,
              child: PublishedFaqSheet(faqStream: faqStream),
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: 'Frequently Asked Questions',
      child: OutlinedButton.icon(
        key: const Key('customer-messages-faq'),
        onPressed: () => _open(context),
        icon: const Icon(Icons.help_outline_rounded, size: 17),
        label: const Text('FAQs'),
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.primary,
          side: BorderSide(color: colors.outlineVariant),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          minimumSize: const Size(0, 38),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

class PublishedFaqSheet extends StatelessWidget {
  const PublishedFaqSheet({super.key, required this.faqStream});

  final Stream<Map<String, dynamic>> faqStream;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 10, 10),
          child: Row(
            children: [
              Icon(Icons.help_outline_rounded, color: colors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Frequently Asked Questions',
                  style: TextStyle(
                    color: colors.onSurface,
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Close FAQs',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: colors.outlineVariant),
        Expanded(
          child: StreamBuilder<Map<String, dynamic>>(
            stream: faqStream,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData &&
                  !snapshot.hasError) {
                return const Center(
                  child: CircularProgressIndicator(
                    key: Key('customer-faq-loading'),
                  ),
                );
              }
              if (snapshot.hasError) {
                return _FaqNotice(
                  key: const Key('customer-faq-error'),
                  icon: Icons.error_outline_rounded,
                  message: publishedFaqError(snapshot.error!),
                );
              }
              final items = publishedFaqItems(snapshot.data ?? const {});
              if (items.isEmpty) {
                return const _FaqNotice(
                  key: Key('customer-faq-empty'),
                  icon: Icons.help_center_outlined,
                  message: 'No FAQs have been published yet.',
                );
              }
              return ListView.separated(
                key: const Key('customer-faq-items'),
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
                itemCount: items.length,
                separatorBuilder: (_, _) =>
                    Divider(color: colors.outlineVariant),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return ExpansionTile(
                    tilePadding: const EdgeInsets.symmetric(horizontal: 8),
                    childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                    iconColor: colors.primary,
                    collapsedIconColor: colors.onSurfaceVariant,
                    title: Text(
                      item.question,
                      style: TextStyle(
                        color: colors.onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          item.answer,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 13,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _FaqNotice extends StatelessWidget {
  const _FaqNotice({super.key, required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: colors.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
