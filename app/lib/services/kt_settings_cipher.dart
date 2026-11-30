import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// 远程设置敏感字段的字段级加密，与服务端 `kt/remote_crypto.py` 对应。
///
/// 格式：`v1.<base64url(nonce[12] || ciphertext || tag[16])>`，密钥由 Basic
/// Auth 口令经 PBKDF2-HMAC-SHA256 派生（盐 `kikoeta-transl-settings-v1`、
/// 120000 轮、32 字节）。服务端只保存密文解出的明文并用自身密钥加密落盘。
class KtSettingsCipher {
  static const String _prefix = 'v1.';
  static const int _iterations = 120000;
  static final List<int> _salt = utf8.encode('kikoeta-transl-settings-v1');

  static Future<String> encrypt(String value, String password) async {
    final algorithm = AesGcm.with256bits();
    final key = await _deriveKey(password);
    final nonce = algorithm.newNonce();
    final box = await algorithm.encrypt(
      utf8.encode(value),
      secretKey: key,
      nonce: nonce,
    );
    final blob = <int>[...nonce, ...box.cipherText, ...box.mac.bytes];
    return _prefix + base64Url.encode(blob).replaceAll('=', '');
  }

  static Future<SecretKey> _deriveKey(String password) {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _iterations,
      bits: 256,
    );
    return pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: _salt,
    );
  }
}
