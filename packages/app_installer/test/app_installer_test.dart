// SPDX-License-Identifier: MPL-2.0

import 'package:app_installer/app_installer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const installer = AppInstaller();
  final calls = <MethodCall>[];

  void answer(Object? Function(MethodCall call) answer) {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.getbayun/installer'),
          (call) async {
            calls.add(call);
            return answer(call);
          },
        );
  }

  test('reads the installed version', () async {
    answer(
      (_) => {
        'version': '0.1.0',
        'versionCode': 2001,
        'processors': ['arm64-v8a', 'armeabi-v7a'],
      },
    );
    final app = await installer.installed();
    expect((app.version, app.versionCode), ('0.1.0', 2001));
    expect(app.processors, ['arm64-v8a', 'armeabi-v7a']);
  });

  test('passes on what has to be checked', () async {
    answer((_) => null);
    await installer.install('/a.apk', size: 7, sha256: 'ab');
    expect(calls.single.arguments, {
      'path': '/a.apk',
      'size': 7,
      'sha256': 'ab',
    });
  });

  test('gives up', () async {
    answer((_) => null);
    await installer.cancel();
    expect(calls.single.method, 'cancel');
  });

  for (final (code, problem) in [
    ('blocked', InstallProblem.blocked),
    ('otherKey', InstallProblem.otherKey),
    ('something new', InstallProblem.unknown),
  ]) {
    test('explains "$code"', () async {
      answer((_) => throw PlatformException(code: code, message: 'text'));
      await expectLater(
        installer.install('/a.apk', size: 7, sha256: 'ab'),
        throwsA(
          isA<InstallException>()
              .having((error) => error.problem, 'problem', problem)
              .having((error) => error.message, 'message', 'text'),
        ),
      );
    });
  }
}
