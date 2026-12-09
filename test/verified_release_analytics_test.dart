import 'package:flutter_test/flutter_test.dart';

import 'support/orvix_admin_source.dart';

void main() {
  test('owner analytics exposes verified installation reach by version', () {
    final admin = orvixAdminSource();

    // Per-version reach comes from sessions (orvix_cc_versions), split by
    // platform. It counts installations, never "devices".
    expect(admin, contains('orvix_cc_versions'));
    expect(admin, contains('installations_ever'));
    expect(admin, contains('installations_30d'));
    expect(admin, contains('by_platform'));
    expect(admin, isNot(contains('unique_devices')));
    expect(admin, contains('"Android Mobile"'));
    expect(admin, contains('"Android TV"'));
    expect(admin, contains('"Windows"'));
    expect(admin, contains('"macOS"'));
  });
}
