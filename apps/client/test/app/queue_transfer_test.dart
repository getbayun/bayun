// SPDX-License-Identifier: MPL-2.0

import 'dart:ui';

import 'package:api_client/models.dart';
import 'package:bayun/app/queue_transfer.dart';
import 'package:bayun/data/download_queue.dart';
import 'package:bayun/l10n/generated/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  CurrentDownload now({required bool isReady}) => CurrentDownload(
    id: 1,
    folder: '1-1',
    work: const FullWork(
      id: '1',
      title: 'Senvar',
      editions: [],
      series: [],
      firstPublished: null,
    ),
    isReady: isReady,
    done: 12,
    count: 40,
  );

  test('the notification speaks the language of the device', () {
    final polish = lookupAppLocalizations(const Locale('pl'));
    final notice = describeDownload(polish, now(isReady: false));
    expect(notice.title, 'Senvar');
    expect(notice.text, '12 z 40 stron');
    expect(notice.pausedText, 'Wstrzymane · 12 z 40 stron');
    expect('${notice.link}', '/downloads');
    expect(notice.pause, 'Wstrzymaj');
    expect(notice.cancel, 'Anuluj');
    expect(
      describeDownload(polish, now(isReady: true)).text,
      'Miniatury: 12 z 40',
    );
  });
}
