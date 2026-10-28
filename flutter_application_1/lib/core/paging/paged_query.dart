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
/// What [PageNav] needs from a pager (server [PagedQuery] or [LocalPager]).
abstract class Pager implements Listenable {
  int get page;
  int get pageCount;
  int get total;
  int get firstIndex;
  int get lastIndex;
  bool get loading;
  Object? get error;
  bool get hasPrev;
  bool get hasNext;
  Future<void> first();
  Future<void> prev();
  Future<void> next();
  Future<void> last();
}

/// Pages an in-memory list (the live, bounded "in progress" sections).
class LocalPager<T> extends ChangeNotifier implements Pager {
  LocalPager({this.pageSize = 10});
  final int pageSize;
  List<T> _all = const [];
  @override int page = 0;
  @override bool get loading => false;
  @override Object? get error => null;
  @override int get total => _all.length;
  @override int get pageCount => total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
  @override bool get hasPrev => page > 0;
  @override bool get hasNext => page < pageCount - 1;
  @override int get firstIndex => total == 0 ? 0 : page * pageSize + 1;
  @override int get lastIndex => total == 0 ? 0 : ((page + 1) * pageSize).clamp(0, total);
  List<T> get items => _all.skip(page * pageSize).take(pageSize).toList();

  /// New data; [resetPage] when the filters changed (back to page 1).
  void setItems(List<T> all, {bool resetPage = false}) {
    _all = all;
    if (resetPage) page = 0;
    if (page > pageCount - 1) page = pageCount - 1;
  }

  void _go(int p) { page = p.clamp(0, pageCount - 1); notifyListeners(); }
  @override Future<void> first() async => _go(0);
  @override Future<void> prev() async => _go(page - 1);
  @override Future<void> next() async => _go(page + 1);
  @override Future<void> last() async => _go(pageCount - 1);
}

class PagedQuery<T> extends ChangeNotifier implements Pager {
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
  @override
  @override
  int page = 0;            // 0-based
  @override
  @override
  int total = 0;
  @override
  @override
  bool loading = false;
  @override
  @override
  Object? error;
  int _gen = 0;            // drops results of superseded requests

  @override
  int get pageCount => total == 0 ? 1 : (total + pageSize - 1) ~/ pageSize;
  @override
  bool get hasPrev => page > 0;
  @override
  bool get hasNext => page < pageCount - 1;
  @override
  int get firstIndex => total == 0 ? 0 : page * pageSize + 1;
  @override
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

  @override
  Future<void> first() => _run(() async {
        await _count();
        return _query.limit(pageSize).get();
      }, toPage: 0);

  @override
  Future<void> next() {
    if (!hasNext || _docs.isEmpty) return Future.value();
    return _run(() => _query.startAfterDocument(_docs.last).limit(pageSize).get(),
        toPage: page + 1);
  }

  @override
  Future<void> prev() {
    if (!hasPrev || _docs.isEmpty) return Future.value();
    return _run(() => _query.endBeforeDocument(_docs.first).limitToLast(pageSize).get(),
        toPage: page - 1);
  }

  @override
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
