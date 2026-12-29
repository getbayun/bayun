// SPDX-License-Identifier: MPL-2.0

import 'dart:convert';

import 'package:bayun/data/connection.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/updates.dart';
import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_server.dart';
import '../fakes/fake_updates.dart';
import '../fakes/start_app.dart';

void main() {
  late FakeServer server;
  late FakeUpdates updates;

  setUp(() {
    server = FakeServer()..latestRelease = newRelease();
    updates = FakeUpdates();
  });

  UpdateRepository repository({Connection? connection}) {
    final container = ProviderContainer(
      overrides: [
        savedConnectionProvider.overrideWithValue(connection),
        connectionStoreProvider.overrideWithValue(FakeConnectionStore()),
        httpClientProvider.overrideWithValue(server.client),
        appInstallerProvider.overrideWithValue(updates.installer),
        updateStoreProvider.overrideWithValue(updates.store),
        downloadProvider.overrideWithValue(updates.download),
      ],
    );
    addTearDown(container.dispose);
    return container.read(updateRepositoryProvider);
  }

  Future<Release?> check() async {
    final app = await updates.installer.installed();
    return await repository().check(app);
  }

  test('compares versions by numbers', () {
    expect(compareVersions('0.10.0', '0.9.1'), isPositive);
    expect(compareVersions('1.0.0', '1.0.0'), isZero);
    expect(compareVersions('0.1.0', '0.1.1'), isNegative);
  });

  test('an early version shows only the changes since the installed one', () {
    final release = Release.fromJson(
      {
        ...newRelease(),
        'version': '0.1.2-dev.22',
        'changes': {
          'en': ['22', '21', '20', '19', '18'],
        },
      },
      ['arm64-v8a'],
    )!;
    expect(release.changesSince('0.1.2-dev.19', 'en'), ['22', '21', '20']);
    expect(release.changesSince('0.1.2-dev.2', 'en'), hasLength(5));
    // The count starts again after a stable version.
    expect(release.changesSince('0.1.1-dev.30', 'en'), hasLength(5));
    expect(release.changesSince('0.1.1', 'en'), hasLength(5));
  });

  test('finds a newer version for the processor', () async {
    final release = (await check())!;
    expect((release.version, release.versionCode), ('0.2.0', 2002));
    expect(release.sha256, 'ab12');
  });

  test('ignores the same version and other processors', () async {
    server.latestRelease = newRelease(versionCode: 2001);
    expect(await check(), isNull);
    server.latestRelease = newRelease();
    updates.installer.processors = ['x86'];
    expect(await check(), isNull);
  });

  test('says nothing about the app, the device or the server', () async {
    await check();
    expect(server.requests, hasLength(2));
    for (final request in server.requests) {
      expect(request.headers, isEmpty);
      expect(request.url.query, isEmpty);
      expect(request.body, isEmpty);
    }
  });

  test('checks once a day, unless the person turned it off', () async {
    final noon = DateTime(2026, 12, 28, 12);
    Future<bool> isTime(DateTime now) =>
        withClock(Clock.fixed(now), repository().isTime);

    expect(await isTime(noon), isTrue);
    updates.store.last = (noon, '{}');
    expect(await isTime(noon.add(const Duration(hours: 23))), isFalse);
    expect(await isTime(noon.add(const Duration(days: 1))), isTrue);
    expect(await isTime(noon.subtract(const Duration(days: 2))), isTrue);
    updates.store.daily = false;
    expect(await isTime(noon.add(const Duration(days: 9))), isFalse);
  });

  test('remembers the release from the last check', () async {
    final app = await updates.installer.installed();
    expect(await repository().known(app), isNull);
    updates.store.last = (DateTime(2026), jsonEncode(newRelease()));
    expect((await repository().known(app))!.version, '0.2.0');
    updates.store.last = (DateTime(2026), 'something else');
    expect(await repository().known(app), isNull);
  });

  test('knows the version of the server', () async {
    expect(await repository().serverVersion(), isNull);
    server.version = '0.3.0';
    final connected = repository(connection: connectedToTavi);
    expect(await connected.serverVersion(), '0.3.0');
    server.version = '';
    expect(await connected.serverVersion(), '0.0.0');
  });
}
