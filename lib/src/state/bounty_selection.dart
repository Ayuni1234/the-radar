import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The bounty card / map pin the operator currently has selected.
///
/// Shared between the π Bounties board and the Radar Map so selecting a pin on
/// the map highlights the same card on the board (and the other way round).
/// Null means no explicit choice yet; the board falls back to its nearest open
/// task.
final selectedBountyProvider =
    NotifierProvider<SelectedBountyController, String?>(
        SelectedBountyController.new);

class SelectedBountyController extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) {
    if (state == id) return;
    state = id;
  }

  void clear() => select(null);
}
