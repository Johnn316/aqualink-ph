import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// True server-side pagination over a Firestore query.
///
/// Pages are fetched with `limit(pageSize)` and cursors — `startAfter` the
/// current page's last doc for Next, `endBefore` its first doc with
/// `limitToLast` for Prev, and `limitToLast(remainder)` for Last — so only
/// one page is ever read. The total ("Showing 11–20 of 312") comes from a
/// `count()` aggregate. Changing the query (filters, sort) goes back to page 1.
///
/// The query MUST have an orderBy (cursors need one); add a unique tiebreak
/// (e.g. `FieldPath.documentId`) when the sort field may repeat.
class PagedQuery<T> extends ChangeNotifier {
  PagedQuery({
    required Query<Map<String, dynamic>> query,
    required this.map,
    this.pageSize = 10,
    this.keep,
  }) : _query = query;

  final T Function(DocumentSnapshot<Map<String, dynamic>> doc) map;
  final int pageSize;
  /// Optional client-side guard (e.g. skip malformed docs). Pages may then
  /// show fewer than [pageSize] rows; totals still come from count().
  final bool Function(T item)? keep;

  Query<Map<String, dynamic>> _query;
  List<DocumentSnapshot<Map<String, dynamic>>> _docs = const [];
  List<T> items = const [];
  int page = 0;            // 0-based
  int total = 0;
  bool loading = false;
  Object? error;
  int _gen = 0;            // drops results of superseded requests

  int get pageCount => total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
  bool get hasPrev => page > 0;
  bool get hasNext => page < pageCount - 1;
  int get firstIndex => total == 0 ? 0 : page * pageSize + 1;
  int get lastIndex => total == 0 ? 0 : (page * pageSize + _docs.length).clamp(0, total);

  /// Replace the query (new filters/sort) and reload page 1.
  Future<void> setQuery(Query<Map<String, dynamic>> q) {
    _query = q;
    return first();
  }

  Future<void> refresh() => _run(() async {
        await _count();
        if (page == 0 || _docs.isEmpty) return _query.limit(pageSize).get();
        return _query.startAtDocument(_docs.first).limit(pageSize).get();
      }, keepPage: true);

  Future<void> first() => _run(() async {
        await _count();
        return _query.limit(pageSize).get();
      }, toPage: 0);

  Future<void> next() {
    if (!hasNext || _docs.isEmpty) return Future.value();
    return _run(() => _query.startAfterDocument(_docs.last).limit(pageSize).get(),
        toPage: page + 1);
  }

  Future<void> prev() {
    if (!hasPrev || _docs.isEmpty) return Future.value();
    return _run(() => _query.endBeforeDocument(_docs.first).limitToLast(pageSize).get(),
        toPage: page - 1);
  }

  Future<void> last() => _run(() async {
        await _count();
        final rem = total - (pageCount - 1) * pageSize;
        return _query.limitToLast(rem <= 0 ? pageSize : rem).get();
      }, toLast: true);

  Future<void> _count() async {
    final agg = await _query.count().get();
    total = agg.count ?? 0;
  }

  Future<void> _run(Future<QuerySnapshot<Map<String, dynamic>>> Function() fetch,
      {int? toPage, bool toLast = false, bool keepPage = false}) async {
    final gen = ++_gen;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final snap = await fetch();
      if (gen != _gen) return;
      _docs = snap.docs;
      items = [
        for (final d in snap.docs)
          if (keep == null || keep!(map(d))) map(d),
      ];
      if (toLast) {
        page = pageCount - 1;
      } else if (toPage != null) {
        page = toPage;
      } else if (!keepPage) {
        page = 0;
      }
      if (page > pageCount - 1) page = pageCount - 1;
    } catch (e) {
      if (gen != _gen) return;
      error = e;
      debugPrint('PagedQuery error: $e');
    } finally {
      if (gen == _gen) {
        loading = false;
        notifyListeners();
      }
    }
  }
}
