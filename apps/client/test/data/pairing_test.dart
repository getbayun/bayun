// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/pairing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reads a link, also one that a browser passed to the app', () {
    for (final (text, server) in [
      (
        ' https://bayun.example.org/connect#K7QP-2M9X ',
        'https://bayun.example.org',
      ),
      (
        'http://192.168.1.10:7296/connect#K7QP-2M9X',
        'http://192.168.1.10:7296',
      ),
      (
        'https://example.org/bayun/connect#K7QP-2M9X',
        'https://example.org/bayun',
      ),
    ]) {
      final link = PairingLink.parse(text)!;
      expect('${link.server}', server);
      expect(link.code, 'K7QP-2M9X');
      expect('${link.address}', text.trim());

      final inApp = PairingLink.parse('${link.appAddress}')!;
      expect(inApp.address, link.address);
    }
  });

  test('ignores everything else', () {
    for (final text in [
      '',
      'bayun.example.org',
      'https://bayun.example.org',
      'https://bayun.example.org/connect',
      'https://bayun.example.org/connect#',
      'ftp://bayun.example.org/connect#K7QP-2M9X',
      'bayun://connect',
      'bayun://connect?link=bayun%3A%2F%2Fconnect',
      'bayun://connect?link=https%3A%2F%2Fbayun.example.org',
    ]) {
      expect(PairingLink.parse(text), isNull, reason: text);
    }
  });
}
