// SPDX-License-Identifier: MPL-2.0

import 'package:bayun/data/account.dart';
import 'package:bayun/data/connection.dart';
import 'package:bayun/data/cover_files.dart';
import 'package:bayun/data/downloads.dart';
import 'package:bayun/data/server.dart';
import 'package:bayun/data/waiting_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fakes/fake_server.dart';

void main() {
  late FakeServer server;
  late FakeConnectionStore store;

  setUp(() {
    server = FakeServer();
    store = FakeConnectionStore();
  });

  ProviderContainer container({Uri? ownServer}) => ProviderContainer.test(
    overrides: [
      httpClientProvider.overrideWithValue(server.client),
      connectionStoreProvider.overrideWithValue(store),
      downloadRepositoryProvider.overrideWithValue(null),
      coverFilesProvider.overrideWithValue(null),
      waitingStoreProvider.overrideWithValue(MemoryWaitingStore()),
      ownServerProvider.overrideWithValue(ownServer),
    ],
  );

  Matcher fails(ServerProblem problem) => throwsA(
    predicate((error) => ServerProblem.of(error!) == problem, '$problem'),
  );

  test('understands what people type as an address', () {
    String all(String text) => ServerRepository.addresses(text).join(' ');

    expect(
      all(' bayun.example.org '),
      'https://bayun.example.org http://bayun.example.org',
    );
    expect(
      all('192.168.1.10:7296'),
      'https://192.168.1.10:7296 http://192.168.1.10:7296',
    );
    expect(all('http://bayun.local:7296/'), 'http://bayun.local:7296');
    expect(
      all('HTTPS://example.org/bayun/?a=b#c'),
      'https://example.org/bayun',
    );
    for (final wrong in ['', ' ', 'my server', 'ftp://example.org', '://']) {
      expect(all(wrong), isEmpty, reason: wrong);
    }
  });

  test('prefers an encrypted connection', () async {
    final repository = container().read(serverRepositoryProvider);
    expect(await repository.find('bayun.example.org'), server.address);
    expect(server.requests, hasLength(1));

    server.address = Uri.parse('http://192.168.1.10:7296');
    expect(await repository.find('192.168.1.10:7296'), server.address);
  });

  test('says why a server was not found', () async {
    final find = container().read(serverRepositoryProvider).find;
    await expectLater(find('no address'), fails(ServerProblem.wrongAddress));
    await expectLater(find('other.example'), fails(ServerProblem.unreachable));
    server.proxyError = 404;
    await expectLater(
      find(server.address.toString()),
      fails(ServerProblem.notBayun),
    );
    server.proxyError = 502;
    await expectLater(
      find(server.address.toString()),
      fails(ServerProblem.unreachable),
    );
  });

  Future<Connection> signIn(ProviderContainer container) async {
    final connection = await container
        .read(serverRepositoryProvider)
        .signIn(
          server.address,
          login: 'tavi',
          password: 'correct horse',
          deviceName: 'Phone',
        );
    await container.read(connectionProvider.notifier).connect(connection);
    return connection;
  }

  test('sends the token and the profile', () async {
    final app = container();
    final connection = await signIn(app);
    expect(connection.token, 'secret');
    expect(store.saved, connection);
    expect(connection.toJson().toString(), isNot(contains('secret')));

    await app
        .read(connectionProvider.notifier)
        .chooseProfile(id: '1', name: 'Tavi');
    await app.read(accountRepositoryProvider).profiles();
    expect(
      server.requests.last.headers,
      containsPair('Authorization', 'Bearer secret'),
    );
    expect(server.requests.last.headers, containsPair('X-Profile-Id', '1'));
  });

  test('a browser never sees the token', () async {
    final app = container(ownServer: server.address);
    expect((await signIn(app)).token, isNull);
    await app.read(accountRepositoryProvider).profiles();
    expect(server.requests.last.headers, containsPair('X-Bayun-App', '1'));
    expect(
      server.requests.last.headers,
      isNot(containsPair('Authorization', anything)),
    );
  });

  test('forgets the server that disconnected the device', () async {
    final app = container();
    await signIn(app);
    server.proxyError = 401;
    final account = app.read(accountRepositoryProvider);
    await expectLater(account.profiles(), throwsA(anything));
    expect(store.saved, isNotNull, reason: 'a proxy asked for a password');

    server
      ..proxyError = null
      ..knowsToken = false;
    await expectLater(account.profiles(), fails(ServerProblem.signedOut));
    expect(store.saved, isNull);
    expect(app.read(connectionProvider), isNull);
  });

  test('signs out also when the device is already disconnected', () async {
    final app = container();
    await signIn(app);
    server.isOnline = false;
    final account = app.read(accountRepositoryProvider);
    await expectLater(account.signOut(), fails(ServerProblem.unreachable));
    expect(store.saved, isNotNull);

    server
      ..isOnline = true
      ..knowsToken = false;
    await account.signOut();
    expect(store.saved, isNull);
  });

  test('a saved connection comes back', () {
    final connection = Connection(
      server: server.address,
      token: 'secret',
      deviceId: '7',
      profileId: '1',
      profileName: 'Tavi',
    );
    final copy = Connection.fromJson(connection.toJson(), token: 'secret');
    expect(copy.toJson(), connection.toJson());
    expect(copy.token, 'secret');
  });
}
