import 'package:flutter/services.dart';

import 'watch_party_models.dart';

/// Invite codes the way people type, paste and read them: eight letters and
/// digits, shown as "ABCD-EFGH".
///
/// Only presentation lives here. The backend compares the letters and digits,
/// upper-cased ([WatchPartyRoom.normalizeCode]), and decides what exists.
abstract final class WatchPartyInviteCode {
  static const length = 8;

  /// The letters and digits so far, upper-cased, at most [length] of them.
  static String characters(String input) {
    final code = WatchPartyRoom.normalizeCode(input);
    return code.length > length ? code.substring(0, length) : code;
  }

  /// "ABCD-EFGH". A partial code gets its dash from the fifth character on.
  static String format(String input) {
    final code = characters(input);
    return code.length > 4
        ? '${code.substring(0, 4)}-${code.substring(4)}'
        : code;
  }

  /// Whether [input] holds exactly one code's worth of letters and digits.
  static bool isComplete(String input) =>
      WatchPartyRoom.normalizeCode(input).length == length;

  // Codes are written in capitals, so a capitalised group of eight wins over
  // two ordinary four-letter words ("with code ABCD-EFGH").
  static final _written = RegExp(
    r'(?<![A-Za-z0-9])([A-Z0-9]{4})[ -]?([A-Z0-9]{4})(?![A-Za-z0-9])',
  );

  /// The invite code in pasted text: the code alone in any case, or written
  /// inside a message such as "Join my room: ABCD-EFGH". Null when there is
  /// none.
  static String? find(String text) {
    if (isComplete(text)) return format(text);
    final match = _written.firstMatch(text);
    if (match == null) return null;
    return format('${match.group(1)}${match.group(2)}');
  }
}

/// Keeps an invite code field to upper-case letters and digits, with the dash
/// in place, however the code is typed or pasted. The caret stays after the
/// same character it followed.
class WatchPartyInviteCodeFormatter extends TextInputFormatter {
  const WatchPartyInviteCodeFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    // A whole message pasted into the field: keep the code inside it.
    final pasted =
        WatchPartyRoom.normalizeCode(text).length > WatchPartyInviteCode.length
            ? WatchPartyInviteCode.find(text)
            : null;
    final formatted = pasted ?? WatchPartyInviteCode.format(text);
    if (formatted == text) return newValue;

    final int caret;
    if (pasted != null || !newValue.selection.isValid) {
      caret = formatted.length;
    } else {
      final end = newValue.selection.extentOffset.clamp(0, text.length);
      final before =
          WatchPartyInviteCode.characters(text.substring(0, end)).length;
      // The dash sits after the fourth character once there is a fifth.
      caret = (before > 4 ? before + 1 : before).clamp(0, formatted.length);
    }
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: caret),
    );
  }
}
