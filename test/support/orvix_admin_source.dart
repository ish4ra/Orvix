import 'dart:io';

/// The Control Center's source, for tests that check what it exposes: the
/// orvix-admin Edge Function (modules, without Deno tests and test helpers)
/// and the page in control-center/web (index.html and its modules, without
/// vendored libraries).
String orvixAdminSource() {
  List<File> sources(String dir, String extension) => Directory(dir)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith(extension))
      .toList();

  final files = <File>[
    ...sources('supabase/functions/orvix-admin', '.ts').where((f) {
      final name = f.uri.pathSegments.last;
      return !name.endsWith('_test.ts') && !name.startsWith('test_');
    }),
    File('control-center/web/index.html'),
    ...sources('control-center/web/src', '.js'),
  ]..sort((a, b) => a.path.compareTo(b.path));
  return files.map((f) => f.readAsStringSync()).join('\n');
}
