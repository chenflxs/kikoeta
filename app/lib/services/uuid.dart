import 'dart:math';

/// Generates a random RFC 4122 version 4 UUID in lowercase hex form.
String newUuidV4() {
  final random = Random.secure();
  String group(int length) {
    const hex = '0123456789abcdef';
    return List.generate(length, (_) => hex[random.nextInt(hex.length)]).join();
  }

  return '${group(8)}-${group(4)}-4${group(3)}-'
      '${const ['8', '9', 'a', 'b'][random.nextInt(4)]}${group(3)}-${group(12)}';
}
