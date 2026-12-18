part of 'main.dart';

extension _Panels on _DashboardState {
  Widget sourceList() => ListView.builder(
    padding: const EdgeInsets.symmetric(horizontal: 20),
    itemCount: sources.length + 1,
    itemBuilder: (c, i) {
      if (i == 0) {
        return const Padding(
          padding: EdgeInsets.only(bottom: 14),
          child: Text(
            'Kayıt yapan uygulamalar burada görünür. Tümü akışından gizlenenleri kendi filtresinde bulabilirsin.',
          ),
        );
      }
      final s = sources[i - 1];
      final pkg = s['source'];
      return ExpansionTile(
        tilePadding: EdgeInsets.zero,
        leading: BadgeIcon(s['app'], pkg),
        title: Text(s['app']),
        subtitle: Text(
          "${s['count']} bildirim · ${s['blocked']
              ? 'Kayıt kapalı'
              : s['hidden']
              ? 'Gizli'
              : 'Etkin'}",
        ),
        children: [
          Align(alignment: Alignment.centerLeft, child: Text(pkg)),
          for (final flag in ['hidden', 'blocked'])
            SwitchListTile(
              title: Text(
                flag == 'hidden'
                    ? 'Tümü akışından gizle'
                    : 'Yeni kayıtları engelle',
              ),
              value: s[flag],
              onChanged: (v) =>
                  run('policy', {'flag': flag, 'source': pkg, 'value': v}),
            ),
          Wrap(
            children: [
              TextButton(
                onPressed: () => select(pkg),
                child: const Text('Geçmişi aç'),
              ),
              TextButton(
                onPressed: () async {
                  if (await confirm(
                    context,
                    'Geçmişi sil?',
                    "${s['app']} kayıtları ve sürümleri silinecek.",
                  )) {
                    await run('delete', {'scope': 'source', 'source': pkg});
                  }
                },
                child: const Text('Geçmişi sil'),
              ),
            ],
          ),
        ],
      );
    },
  );
  Future<void> setDays(int days) async {
    if (days == status['days']) return;
    try {
      final count = await request('estimate', {'days': days});
      if (!mounted) return;
      if (await confirm(
        context,
        'Saklama süresi · ${amount(days)}',
        days == 0
            ? 'Otomatik temizleme duracak.'
            : 'Favoriler dahil $days günden eski $count sürüm veya modül kaydı şimdi silinecek. Sonraki temizlikler uygulama açıldığında veya yeni kayıt geldiğinde yapılır.',
        yes: 'Uygula',
      )) {
        await run('days', {'days': days});
      }
    } on PlatformException {
      if (mounted) message(context, 'Süre değiştirilemedi.');
    }
  }

  Future<void> transfer(String mode, {String kind = ''}) async {
    String? password;
    if (mode != 'import') {
      final field = GlobalKey<FormState>();
      String entry = '';
      password = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(
            mode == 'backup' ? 'Şifreli yedek oluştur' : 'Yedeği arşive ekle',
          ),
          content: SingleChildScrollView(
            child: Form(
              key: field,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    mode == 'backup'
                        ? 'Yedek bildirimleri, görselleri ve favorileri içerir. Modül günlükleri ve ayarlar dahil değildir. Parolayı unutursan kurtarılamaz.'
                        : 'Kayıtlar mevcut arşive eklenir. Aynı sürümler atlanır. Saklama süren uygulanır.',
                  ),
                  TextFormField(
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Parola'),
                    onChanged: (v) => entry = v,
                    validator: (v) => entry.length < 12 || entry.length > 256
                        ? '12–256 karakter kullan.'
                        : null,
                  ),
                  if (mode == 'backup')
                    TextFormField(
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'Parola tekrarı',
                      ),
                      validator: (v) => v != entry ? 'Parolalar farklı.' : null,
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              onPressed: () {
                if (field.currentState!.validate()) Navigator.pop(c, entry);
              },
              child: const Text('Dosya seç'),
            ),
          ],
        ),
      );
      if (password == null || !mounted) return;
    }
    await run('file', {'mode': mode, 'password': password ?? '', 'kind': kind});
  }

  Widget header(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 20, 0, 6),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: Theme.of(context).colorScheme.primary,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
  Widget toggle(String title, String key, String subtitle) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(subtitle),
    value: flag(key),
    onChanged: busy ? null : (v) => run(key, {'value': v}),
  );
  Widget settings() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
    children: [
      toggle('Bildirim kaydı', 'enabled', 'Durdurmak eski kayıtları silmez.'),
      if (ios)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Kestirmeler kurulum rehberi'),
          subtitle: Text(
            flag('connected')
                ? 'Son kayıt: ${stamp(status['lastCapture'])}'
                : 'Henüz otomasyondan bildirim gelmedi.',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: guide,
        ),
      if (!ios) ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Sistem bildirim erişimi'),
        trailing: const Icon(Icons.open_in_new),
        onTap: () => run('access'),
      ),
      if (!ios) toggle(
        'Arka plan koruması',
        'foreground',
        flag('running')
            ? 'Ön plan hizmeti etkin. Pil tüketimi artabilir.'
            : 'Kaydı aç ve yeniden başlatma sonrası uygulamaya dön.',
      ),
      if (flag('tecno'))
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tecno güç yönetimi'),
          subtitle: const Text(
            'Kayıt gecikirse PingStow için “Kısıtlama yok” seç. Pil tüketimi artabilir.',
          ),
          onTap: () => run('powerSettings'),
        ),
      if (flag('foreground') && !flag('canNotify'))
        TextButton(
          onPressed: () => run('notifications'),
          child: const Text('Kayıt bildirimini göster'),
        ),
      const Divider(),
      header('Gizlilik ve depolama'),
      toggle(
        'Arşiv kilidi',
        'lock',
        'Geri döndüğünde biyometri veya telefon kilidiyle doğrula.',
      ),
      if (!ios) toggle(
        'Bildirim görselleri',
        'pictures',
        'Yalnızca Android’in sunduğu büyük görselleri küçülterek sakla.',
      ),
      const Text('Saklama süresi'),
      Wrap(
        spacing: 6,
        children: [
          for (final d in [7, 30, 90, 0])
            ChoiceChip(
              label: Text(amount(d)),
              selected: d == status['days'],
              onSelected: (_) => setDays(d),
            ),
        ],
      ),
      if (flag('transfer'))
        Wrap(
          children: [
            TextButton.icon(
              icon: const Icon(Icons.lock_outline),
              onPressed: busy ? null : () => transfer('backup'),
              label: const Text('Yedekle'),
            ),
            TextButton.icon(
              icon: const Icon(Icons.restore),
              onPressed: busy ? null : () => transfer('restore'),
              label: const Text('Geri yükle'),
            ),
          ],
        )
      else if (ios)
        const Text('Parolalı yedekleme iOS sürümüne henüz eklenmedi.')
      else
        const Text('Parolalı yedekleme Android 8 ve üzerini gerektirir.'),
      const Divider(),
      if (!ios) header('İsteğe bağlı modüller'),
      if (!ios) const Text(
        'Kapalı modüller veri toplamaz. Kapatmak eski kayıtları silmez. Her modül en son 2.000 kaydı tutar.',
      ),
      if (!ios) for (final e in modules.entries)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(e.value.$1),
          subtitle: Text(e.value.$2),
          secondary: Icon(e.value.$3),
          value: active.contains(e.key),
          onChanged: (v) async {
            if (v && e.key == 'apps' && !flag('usage')) {
              if (await confirm(
                context,
                'Kullanım erişimi gerekiyor',
                'Android ayarlarından PingStow’a kullanım erişimi verip bu modülü tekrar aç.',
                yes: 'Ayarlara git',
              )) {
                await run('usage');
              }
              return;
            }
            await run('module', {'kind': e.key, 'value': v});
          },
        ),
      const Divider(),
      TextButton.icon(
        onPressed: busy
            ? null
            : () async {
                if (await confirm(
                  context,
                  'Tüm arşivi sil?',
                  'Tüm bildirimler, sürümler, görseller, favoriler ve modül kayıtları kalıcı olarak silinir.',
                  yes: 'Tümünü sil',
                )) {
                  await run('delete', {'scope': 'all'});
                }
              },
        icon: const Icon(Icons.delete_outline),
        label: const Text('Tüm arşivi sil'),
      ),
      Center(child: Text('PingStow 0.3.0 · ${ios ? 'iOS' : 'Android'}')),
    ],
  );
  Widget moduleList() => ListView(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    children: [
      for (final k in active)
        Card(
          elevation: 0,
          child: ListTile(
            leading: Icon(modules[k]!.$3),
            title: Text(modules[k]!.$1),
            subtitle: Text(modules[k]!.$2),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => Events(k, () => transfer('import', kind: k)),
              ),
            ),
          ),
        ),
    ],
  );
}

class Events extends StatefulWidget {
  final String kind;
  final Future<void> Function() pick;
  const Events(this.kind, this.pick, {super.key});
  @override
  State<Events> createState() => _EventsState();
}

class _EventsState extends State<Events> {
  List<Item> data = [];
  bool more = false, busy = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool next = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final page = parse(
        await request('events', {
          'kind': widget.kind,
          if (next) 'before': data.last['id'],
        }),
      );
      if (mounted) {
        setState(() {
          data = next ? [...data, ...page] : page;
          more = page.length == 100;
        });
      }
    } on PlatformException {
      if (mounted) message(context, 'Kayıt okunamadı.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(modules[widget.kind]!.$1),
      actions: [
        IconButton(
          tooltip: 'Yenile',
          onPressed: load,
          icon: const Icon(Icons.refresh),
        ),
        IconButton(
          tooltip: 'Günlüğü temizle',
          onPressed: () async {
            if (await confirm(
              context,
              'Modül kayıtlarını sil?',
              'Diğer kayıtlar korunur.',
            )) {
              try {
                await request('delete', {
                  'scope': 'events',
                  'kind': widget.kind,
                });
                if (mounted) await load();
              } on PlatformException {
                if (context.mounted) message(context, 'Silinemedi.');
              }
            }
          },
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (['developer', 'system'].contains(widget.kind))
            ListTile(
              title: const Text('Metin günlüğü ekle'),
              subtitle: const Text(
                'En fazla 256 KB ve 500 satır. Gizli bilgileri içe aktarmadan önce kaldır.',
              ),
              trailing: const Icon(Icons.upload_file),
              onTap: () async {
                await widget.pick();
                if (mounted) await load();
              },
            ),
          if (busy) const LinearProgressIndicator(),
          if (!busy && data.isEmpty) const Text('Henüz kayıt yok.'),
          Expanded(
            child: RefreshIndicator(
              onRefresh: load,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: data.length + (more ? 1 : 0),
                itemBuilder: (c, i) {
                  if (i == data.length) {
                    return TextButton(
                      onPressed: () => load(next: true),
                      child: const Text('Daha fazla'),
                    );
                  }
                  return ListTile(
                    title: Text(data[i]['body']),
                    subtitle: Text(stamp(data[i]['time'])),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class ShortcutGuide extends StatelessWidget {
  const ShortcutGuide({super.key});
  static const steps = [
    (
      'Yeni otomasyon oluştur',
      'Aşağıdaki düğmeyle Kestirmeler uygulamasına geç ve yeni bir otomasyon oluştur.',
    ),
    (
      'Bildirim tetikleyicisini seç',
      'Otomasyon aramasında “Bildirim”i seç. Kaydetmek istediğin uygulamaları ekle. Filtre ekleme.',
    ),
    (
      'Hemen çalıştır',
      '“Hemen Çalıştır”ı seç ve çalıştırınca bildir seçeneğini kapat. Böylece her bildirimde sana sormaz.',
    ),
    (
      '“Bildirimi Kaydet” eylemini ekle',
      'Eylem aramasına PingStow yaz. Uygulama, Başlık ve Metin alanlarına bildirimin aynı adlı değerlerini bağla.',
    ),
    (
      'Önizlemeleri aç',
      'Ayarlar › Bildirimler › Önizlemeleri Göster “Her Zaman” olmazsa kilitliyken gelen bildirimler metinsiz kaydedilebilir.',
    ),
    (
      'Dene',
      'Seçtiğin bir uygulamadan bildirim gelince PingStow’un Geçmiş sekmesinde görünmeli.',
    ),
  ];
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Kestirmeler kurulumu')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
        children: [
          const Text(
            'iOS diğer uygulamaların bildirimlerini doğrudan okumaya izin vermez. iOS 27 ile gelen Kestirmeler bildirim tetikleyicisi, seçtiğin uygulamaların bildirimlerini PingStow’a iletir. Hiçbir veri cihazdan çıkmaz.',
          ),
          const SizedBox(height: 12),
          for (final (i, step) in steps.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(child: Text('${i + 1}')),
              title: Text(step.$1),
              subtitle: Text(step.$2),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: () async {
              try {
                await request('shortcuts');
              } on PlatformException {
                if (context.mounted) message(context, 'Kestirmeler açılamadı.');
              }
            },
            icon: const Icon(Icons.open_in_new),
            label: const Text('Kestirmeler’i aç'),
          ),
          const SizedBox(height: 16),
          const Text(
            'Not: iOS otomasyonu her bildirimde çalıştırmayabilir. PingStow yalnızca Kestirmeler’in ilettiği bildirimleri görebilir.',
          ),
        ],
      ),
    ),
  );
}
