class NewOrderAlertCandidate {
  const NewOrderAlertCandidate({
    required this.id,
    required this.status,
    required this.orderCategory,
    required this.isHistorical,
  });

  final String id;
  final String status;
  final String orderCategory;
  final bool isHistorical;

  bool get isAlertable => id.isNotEmpty && !isHistorical && status == 'Pending';
}

class NewOrderSnapshotTracker {
  final Set<String> _knownIds = <String>{};
  bool _initialized = false;

  List<String> process(Iterable<NewOrderAlertCandidate> candidates) {
    final alertable = candidates.where((candidate) => candidate.isAlertable);
    if (!_initialized) {
      _knownIds.addAll(alertable.map((candidate) => candidate.id));
      _initialized = true;
      return const <String>[];
    }

    final added = <String>[];
    for (final candidate in alertable) {
      if (_knownIds.add(candidate.id)) added.add(candidate.id);
    }
    return added;
  }

  void reset() {
    _knownIds.clear();
    _initialized = false;
  }
}

({bool showVisibleAlert, bool playSound}) newOrderAlertDecision({
  required bool soundEnabled,
}) => (showVisibleAlert: true, playSound: soundEnabled);
