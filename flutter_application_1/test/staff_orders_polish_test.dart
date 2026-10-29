import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_application_1/core/paging/paged_query.dart';
import 'package:flutter_application_1/core/payments/payment_request_id.dart';
import 'package:flutter_application_1/core/widgets/responsive_date_range_picker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('staff Orders RangeError regression', () {
    test('payment request ids never use a zero or 32-bit boundary', () {
      final random = _RecordingRandom();
      final id = newPaymentRequestId(
        now: DateTime.fromMicrosecondsSinceEpoch(123456),
        random: random,
      );

      expect(id, '123456_0000000100020003');
      expect(random.maxValues, everyElement(1 << 16));
      expect(random.maxValues, isNot(contains(0)));
      expect(random.maxValues, isNot(contains(1 << 32)));
    });

    test('empty and newly filtered local pages remain on a valid page', () {
      final pager = LocalPager<int>(pageSize: 10);
      addTearDown(pager.dispose);

      pager.setItems(List.generate(20, (index) => index));
      pager.last();
      expect(pager.page, 1);

      pager.setItems(const [], resetPage: true);
      expect(pager.page, 0);
      expect(pager.pageCount, 1);
      expect(pager.items, isEmpty);
      expect(pager.hasNext, isFalse);
      expect(pager.hasPrev, isFalse);
    });
  });

  group('responsive date-range picker', () {
    test('390px uses safe full-screen layout', () {
      final layout = DateRangePickerLayout.forViewport(const Size(390, 844));
      expect(layout.fullScreen, isTrue);
      expect(layout.insetPadding, EdgeInsets.zero);
    });

    test('1366px constrains the dialog to 560 by 640', () {
      final layout = DateRangePickerLayout.forViewport(const Size(1366, 768));
      expect(layout.fullScreen, isFalse);
      expect(layout.insetPadding.horizontal, 806);
      expect(layout.insetPadding.vertical, 128);
      expect(1366 - layout.insetPadding.horizontal, 560);
      expect(768 - layout.insetPadding.vertical, 640);
    });
  });
}

class _RecordingRandom implements Random {
  final List<int> maxValues = [];
  int _value = 0;

  @override
  int nextInt(int max) {
    maxValues.add(max);
    return _value++;
  }

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;
}
