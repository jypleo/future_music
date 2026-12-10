import 'dart:math';

/// The remaining bag belongs to the furthest visited point, so back/forward
/// walks the same history without drawing the unplayed songs again.
class ShuffleState {
  ShuffleState({
    required List<int> history,
    required this.cursor,
    required List<int> remaining,
  }) : history = List.unmodifiable(history),
       remaining = List.unmodifiable(remaining);
  final List<int> history;
  final int cursor;
  final List<int> remaining;
  static const maxHistory = 10000;
  int get current => history[cursor];

  factory ShuffleState.start(List<int> entries, int current, Random random) =>
      ShuffleState(
        history: [current],
        cursor: 0,
        remaining: entries.where((id) => id != current).toList()
          ..shuffle(random),
      );

  ShuffleState next(List<int> entries, Random random) {
    if (cursor < history.length - 1) {
      return ShuffleState(
        history: history,
        cursor: cursor + 1,
        remaining: remaining,
      );
    }
    final bag = remaining.toList();
    if (bag.isEmpty) {
      bag.addAll(entries);
      bag.shuffle(random);
      if (bag.length > 1 && bag.first == current) {
        bag[0] = bag[1];
        bag[1] = current;
      }
    }
    final visits = [...history, bag.removeAt(0)];
    if (visits.length > maxHistory) visits.removeAt(0);
    return ShuffleState(
      history: visits,
      cursor: visits.length - 1,
      remaining: bag,
    );
  }

  ShuffleState previous() => cursor == 0
      ? this
      : ShuffleState(
          history: history,
          cursor: cursor - 1,
          remaining: remaining,
        );

  ShuffleState add(List<int> entries, Random random) {
    final bag = remaining.toList();
    for (final id in entries) {
      bag.insert(random.nextInt(bag.length + 1), id);
    }
    return ShuffleState(history: history, cursor: cursor, remaining: bag);
  }

  /// An explicit next choice branches forward history, returning its old future
  /// entries to the bag so the requested item really plays next.
  ShuffleState prioritize(int id) {
    final visits = history.take(cursor + 1).toList();
    if (visits.length == maxHistory) visits.removeAt(0);
    final nextCursor = visits.length - 1;
    visits.add(id);
    return ShuffleState(
      history: visits,
      cursor: nextCursor,
      remaining: {
        ...history.skip(cursor + 1),
        ...remaining,
      }.where((entry) => entry != id && entry != current).toList(),
    );
  }

  ShuffleState remove(int id, {int? replacement}) {
    final past = history
        .take(cursor + 1)
        .where((entry) => entry != id)
        .toList();
    if (current != id) {
      return ShuffleState(
        history: history.where((entry) => entry != id).toList(),
        cursor: past.length - 1,
        remaining: remaining.where((entry) => entry != id).toList(),
      );
    }
    final next = replacement!;
    if (past.length == maxHistory) past.removeAt(0);
    past.add(next);
    return ShuffleState(
      history: past,
      cursor: past.length - 1,
      remaining: {
        ...history.skip(cursor + 1),
        ...remaining,
      }.where((entry) => entry != id && entry != next).toList(),
    );
  }
}
