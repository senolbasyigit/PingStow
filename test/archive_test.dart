import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingstow/main.dart';

void main() {
  test('Türkçe arama alanları ve süre etiketleri', () {
    expect(fold('KAPIDAYIM İZMİR'), 'kapidayim izmir');
    expect(amount(0), 'Süresiz');
    expect(amount(30), '30 gün');
  });
  testWidgets('Sürüm arama, kaynak seçimi, modül ve silme onayı', (
    tester,
  ) async {
    final rows = [
      for (final (i, body) in ['Şimdi', 'Önceki'].indexed)
        {
          'id': 9 - i,
          'entry': 4,
          'app': 'Deneme',
          'source': 'test.app',
          'body': body,
          'star': false,
          'title': 'Ada',
          'versions': 2,
          'removed': 0,
          'time': 10000 - i,
          'posted': 0,
          'older': i > 0,
        },
    ];
    var deleted = false;
    var protected = true;
    var module = false;
    var hidden = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final d = call.arguments;
      switch (call.method) {
        case 'status':
          return {
            'enabled': true,
            'access': true,
            'connected': true,
            'foreground': protected,
            'running': protected,
            'canNotify': true,
            'modules': <String>[if (module) 'device'],
            'days': 0,
          };
        case 'sources':
          return [
            {
              'app': 'Deneme',
              'source': 'test.app',
              'hidden': hidden,
              'blocked': false,
              'count': 1,
            },
          ];
        case 'page':
          if (deleted) return [];
          if (d['id'] == 4) return rows;
          if (d['q'] == 'önce') return [rows.last];
          return [rows.first];
        case 'icon':
          return null;
        case 'policy':
          hidden = d['value'];
          return null;
        case 'foreground':
          protected = d['value'];
          return null;
        case 'module':
          module = d['value'];
          return null;
        case 'delete':
          deleted = true;
          return null;
      }
      throw StateError(call.method);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> tap(String name) async {
      final target = find.text(name).first;
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(const PingStow());
    await tester.pumpAndSettle();
    expect(find.text('Şimdi'), findsOneWidget);
    expect(find.text('Modüller'), findsNothing);
    await tester.enterText(find.byType(TextField), 'önce');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('Önceki'), findsOneWidget);
    await tap('Ada');
    expect(find.textContaining('İlk kayıt'), findsOneWidget);
    expect(find.text('Şimdi'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap('Kaynaklar');
    await tap('Deneme');
    await tap('Tümü akışından gizle');
    expect(hidden, isTrue);
    await tap('Ayarlar');
    await tap('Arka plan koruması');
    expect(protected, isFalse);
    await tester.scrollUntilVisible(
      find.text('Cihaz olayları'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tap('Cihaz olayları');
    expect(find.text('Modüller'), findsOneWidget);
    await tap('Cihaz olayları');
    expect(find.text('Modüller'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Tüm arşivi sil'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    for (final answer in ['Vazgeç', 'Tümünü sil']) {
      expect(deleted, isFalse);
      await tap('Tüm arşivi sil');
      await tap(answer);
    }
    expect(deleted, isTrue);
  });
  testWidgets('Kilitliyken içerik sorgulanmaz', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return {'locked': true};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const PingStow());
    await tester.pumpAndSettle();
    expect(find.text('Arşivi aç'), findsOneWidget);
    expect(calls, ['status']);
  });
  for (final width in [320.0, 390.0]) {
    testWidgets('Dar ekranda ilk açılış ve ayarlar $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'status') {
          return {
            'modules': modules.keys.toList(),
            'days': 0,
            'enabled': false,
            'tecno': true,
            'transfer': true,
            'foreground': true,
            'canNotify': false,
          };
        }
        return [];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const PingStow());
      await tester.pumpAndSettle();
      expect(find.text('Kaydı etkinleştir'), findsOneWidget);
      await tester.tap(find.text('Modüller'));
      await tester.pumpAndSettle();
      expect(find.text('Cihaz olayları'), findsOneWidget);
      await tester.tap(find.text('Ayarlar'));
      await tester.pumpAndSettle();
      expect(find.text('Tecno güç yönetimi'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Yedekle'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Yedekle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Yedekle'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dosya seç'));
      await tester.pumpAndSettle();
      expect(find.text('12–256 karakter kullan.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('iOS kurulum kartı, rehber ve Android ayarlarının gizlenmesi', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 760);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var enabled = false;
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'status':
          return {
            'locked': false,
            'platform': 'ios',
            'enabled': enabled,
            'access': true,
            'connected': false,
            'lastCapture': 0,
            'modules': <String>[],
            'days': 0,
            'transfer': false,
          };
        case 'enable':
          enabled = call.arguments['value'];
          return null;
        case 'shortcuts':
          return null;
      }
      return [];
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const PingStow());
    await tester.pumpAndSettle();
    expect(find.textContaining('Kestirmeler otomasyonuyla'), findsOneWidget);
    await tester.tap(find.text('Kaydı etkinleştir'));
    await tester.pumpAndSettle();
    expect(enabled, isTrue);
    expect(find.text('Kestirmeler kurulumu'), findsOneWidget);
    expect(find.text('Yeni otomasyon oluştur'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('“Bildirimi Kaydet” eylemini ekle'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.scrollUntilVisible(
      find.text('Kestirmeler’i aç'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Kestirmeler’i aç'));
    await tester.pumpAndSettle();
    expect(calls, contains('shortcuts'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Kurulum'), findsOneWidget);
    expect(find.text('Modüller'), findsNothing);
    await tester.tap(find.text('Ayarlar'));
    await tester.pumpAndSettle();
    expect(find.text('Kestirmeler kurulum rehberi'), findsOneWidget);
    expect(find.text('Sistem bildirim erişimi'), findsNothing);
    expect(find.text('Arka plan koruması'), findsNothing);
    expect(find.text('Bildirim görselleri'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('PingStow 0.3.0 · iOS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('İsteğe bağlı modüller'), findsNothing);
    expect(find.text('Cihaz olayları'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
