import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;

part 'history.dart';
part 'settings.dart';

typedef Item = Map<String, dynamic>;
const channel = MethodChannel('pingstow/archive');
const green = Color(0xff15594e);
const ink = Color(0xff162d2b);
const modules = {
  'device': (
    'Cihaz olayları',
    'Şarj, pil ve ekran değişimleri',
    Icons.battery_charging_full,
  ),
  'system': (
    'Sistem logları',
    'PingStow bağlantı tanıları ve seçilen metin günlükleri',
    Icons.monitor_heart_outlined,
  ),
  'network': (
    'Ağ trafiği',
    '30 saniyelik cihaz toplamı ve bağlantı türü',
    Icons.wifi,
  ),
  'apps': (
    'Uygulama etkinlikleri',
    'Öne gelen ve arka plana geçen uygulamalar',
    Icons.apps_rounded,
  ),
  'developer': (
    'Geliştirici logları',
    'Elle seçtiğin metin günlükleri',
    Icons.code_rounded,
  ),
};

void main() => runApp(const PingStow());
ThemeData theme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: green,
    brightness: brightness,
    primary: dark ? const Color(0xff90dcc4) : green,
    surface: dark ? const Color(0xff101e1d) : const Color(0xfffcfdf9),
    onSurface: dark ? const Color(0xffecf5f0) : ink,
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      scrolledUnderElevation: 0,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 70,
      backgroundColor: scheme.surfaceContainerLow,
      indicatorColor: scheme.primaryContainer,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      border: OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.circular(18),
      ),
    ),
  );
}

String day(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final n = DateTime.now();
  if (DateUtils.isSameDay(d, n)) return 'Bugün';
  if (DateUtils.isSameDay(d, DateTime(n.year, n.month, n.day - 1))) {
    return 'Dün';
  }
  return '${d.day}.${d.month}.${d.year}';
}

String clock(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String stamp(int ms) => '${day(ms)} · ${clock(ms)}';
String fold(String s) =>
    s.toLowerCase().replaceAll('i\u0307', 'i').replaceAll('ı', 'i');
String amount(int n) => n == 0 ? 'Süresiz' : '$n gün';

Future<dynamic> request(String method, [Item? args]) =>
    channel.invokeMethod<dynamic>(method, args);
List<Item> parse(dynamic list) => [
  for (final item in list as List) Item.from(item as Map),
];
void message(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String body, {
  String yes = 'Sil',
}) async {
  return (await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(yes),
            ),
          ],
        ),
      )) ==
      true;
}

class PingStow extends StatefulWidget {
  const PingStow({super.key});
  @override
  State<PingStow> createState() => _PingState();
}

class _PingState extends State<PingStow> with WidgetsBindingObserver {
  final nav = GlobalKey<NavigatorState>();
  final updates = ValueNotifier(0);
  bool hidden = false, locked = true, ready = false;
  Timer? timer;
  int sequence = 0;
  String? error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler((call) async {
      if (!hidden && !(timer?.isActive ?? false)) {
        timer = Timer(const Duration(milliseconds: 280), check);
      }
    });
    check();
  }

  Future<void> check() async {
    final n = ++sequence;
    try {
      final status = await request('status');
      if (!mounted || n != sequence) return;
      final protect = status['locked'] == true;
      if (protect) nav.currentState?.popUntil((r) => r.isFirst);
      setState(() {
        ready = true;
        locked = protect;
        error = null;
      });
      if (!protect) updates.value++;
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          error = e.message;
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      resume();
    } else {
      timer?.cancel();
      sequence++;
      setState(() => hidden = true);
    }
  }

  Future<void> resume() async {
    await check();
    if (mounted &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      setState(() => hidden = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    timer?.cancel();
    channel.setMethodCallHandler(null);
    updates.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: nav,
    debugShowCheckedModeBanner: false,
    title: 'PingStow',
    theme: theme(Brightness.light),
    darkTheme: theme(Brightness.dark),
    builder: (c, child) => Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(excluding: hidden || locked, child: child!),
        if (hidden || locked || !ready)
          Material(
            color: Theme.of(c).colorScheme.surface,
            child: Center(
              child: !ready && error == null
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 48,
                          color: Theme.of(c).colorScheme.primary,
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'PingStow',
                          style: Theme.of(c).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 16),
                        if (error != null) Text(error!),
                        if (!hidden)
                          FilledButton(
                            onPressed: () async {
                              try {
                                await request('unlock');
                                await check();
                              } on PlatformException catch (e) {
                                if (mounted) setState(() => error = e.message);
                              }
                            },
                            child: const Text('Arşivi aç'),
                          ),
                      ],
                    ),
            ),
          ),
      ],
    ),
    home: locked ? const SizedBox.shrink() : Dashboard(updates: updates),
  );
}

class Dashboard extends StatefulWidget {
  final ValueNotifier<int> updates;
  const Dashboard({super.key, required this.updates});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  int tab = 0, revision = 0;
  Item status = {};
  List<Item> sources = [];
  String? source;
  bool busy = false;
  List<String> get active => List<String>.from(status['modules'] ?? []);
  bool flag(String key) => status[key] == true;
  bool get ios => status['platform'] == 'ios';
  String get stateText => flag('failed')
      ? 'Hata'
      : !flag('enabled')
      ? 'Kapalı'
      : ios && !flag('connected')
      ? 'Kurulum'
      : !flag('access')
      ? 'İzin yok'
      : !flag('connected')
      ? 'Bekliyor'
      : 'Bağlı';
  @override
  void initState() {
    super.initState();
    widget.updates.addListener(load);
    load();
  }

  @override
  void dispose() {
    widget.updates.removeListener(load);
    super.dispose();
  }

  Future<void> load() async {
    final token = ++revision;
    try {
      final data = Item.from(await request('status'));
      if (data['locked'] == true) return;
      final items = parse(await request('sources'));
      if (!mounted || token != revision) return;
      setState(() {
        status = data;
        sources = items;
        if (active.isEmpty && tab == 2) tab = 3;
        if (!items.any((s) => s['source'] == source)) source = null;
      });
    } on PlatformException catch (e) {
      if (mounted && e.code != 'locked') {
        message(context, e.message ?? 'Arşiv okunamadı.');
      }
    }
  }

  Future<void> run(String method, [Item? data]) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await request(method, data);
      if (!mounted) return;
      if (method == 'file' && result is int) {
        message(context, '$result kayıt işlendi.');
      }
      await load();
    } on PlatformException catch (e) {
      if (mounted && e.code != 'locked') {
        message(context, e.message ?? 'İşlem tamamlanamadı.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void select(String? pkg) => setState(() {
    source = pkg;
    tab = 0;
  });
  void guide() => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => const ShortcutGuide()),
  );
  Widget setup() {
    final newUser = !flag('enabled');
    if (ios) {
      return Card(
        elevation: 0,
        color: Theme.of(context).colorScheme.primaryContainer,
        margin: const EdgeInsets.only(bottom: 16),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                newUser ? 'Bildirimlerini sakla' : 'Otomasyonu kur',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              const Text(
                'iOS bildirimleri Kestirmeler otomasyonuyla PingStow’a iletir. Seçtiğin uygulamaların bildirimleri yalnızca bu cihazda şifreli saklanır. İlk bildirim gelince bu kart kaybolur.',
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () async {
                  if (newUser) await run('enable', {'value': true});
                  if (mounted) guide();
                },
                child: Text(newUser ? 'Kaydı etkinleştir' : 'Kurulum rehberi'),
              ),
            ],
          ),
        ),
      );
    }
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.primaryContainer,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              newUser
                  ? 'Bildirimlerini sakla'
                  : !flag('access')
                  ? 'Bildirim erişimi gerekiyor'
                  : 'Bağlantı bekleniyor',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 10),
            const Text(
              'Android’in aktardığı özel mesajlar ve hassas bilgiler de bu cihazda saklanabilir. Kaynakları kapatabilir, saklama süresini seçebilir veya kaydı durdurabilirsin.',
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () async {
                if (newUser) await run('enable', {'value': true});
                if (mounted && (!flag('access') || !newUser)) {
                  await run('access');
                }
              },
              child: Text(
                newUser ? 'Kaydı etkinleştir' : 'Bildirim erişimini yönet',
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [0, 1, if (active.isNotEmpty) 2, 3];
    final labels = ['Geçmiş', 'Kaynaklar', 'Modüller', 'Ayarlar'];
    final icons = [
      Icons.history_rounded,
      Icons.layers_outlined,
      Icons.grid_view_rounded,
      Icons.settings_outlined,
    ];
    final color = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: green,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Stack(
                alignment: Alignment.center,
                children: [
                  Icon(
                    Icons.move_to_inbox_rounded,
                    color: Color(0xffbcf1d9),
                    size: 24,
                  ),
                  Positioned(
                    top: 4,
                    child: Icon(
                      Icons.circle,
                      color: Color(0xffffbc72),
                      size: 7,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  'PingStow',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.6,
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => setState(() => tab = 3),
            icon: Icon(
              Icons.circle,
              size: 9,
              color: stateText == 'Bağlı' ? color.primary : color.error,
            ),
            label: Text(stateText),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (busy) const LinearProgressIndicator(),
            if (flag('failed'))
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text(
                  'Yazma hatası. Bazı kayıtlar eksik olabilir. Depolama alanını kontrol et.',
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 16, 12),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  labels[tab],
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.7,
                  ),
                ),
              ),
            ),
            Expanded(
              child: status.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : switch (tab) {
                      0 => HistoryView(
                        revision: revision,
                        sources: sources,
                        source: source,
                        select: select,
                        reload: load,
                        setup:
                            flag('enabled') &&
                                flag('access') &&
                                flag('connected')
                            ? null
                            : setup(),
                      ),
                      1 => sourceList(),
                      2 => moduleList(),
                      _ => settings(),
                    },
            ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tabs.indexOf(tab),
        onDestinationSelected: (i) => setState(() => tab = tabs[i]),
        destinations: [
          for (final i in tabs)
            NavigationDestination(icon: Icon(icons[i]), label: labels[i]),
        ],
      ),
    );
  }
}
