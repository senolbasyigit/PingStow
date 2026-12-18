part of 'main.dart';

class BadgeIcon extends StatelessWidget {
  final String name;
  final String pkg;
  const BadgeIcon(this.name, this.pkg, {super.key});
  static final cache = <String, Future<Uint8List?>>{};
  @override
  Widget build(BuildContext context) {
    final fallback = CircleAvatar(
      backgroundColor: Color.fromARGB(
        255,
        215 + pkg.hashCode % 30,
        227 + pkg.hashCode % 22,
        216 + pkg.length % 36,
      ),
      foregroundColor: ink,
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase()),
    );
    return SizedBox.square(
      dimension: 42,
      child: FutureBuilder<Uint8List?>(
        future: cache.putIfAbsent(
          pkg,
          () => channel
              .invokeMethod<Uint8List>('icon', pkg)
              .catchError((_) => null),
        ),
        builder: (c, s) => s.data == null
            ? fallback
            : Image.memory(s.data!, errorBuilder: (_, _, _) => fallback),
      ),
    );
  }
}

class HistoryView extends StatefulWidget {
  final int revision;
  final List<Item> sources;
  final String? source;
  final void Function(String?) select;
  final Future<void> Function() reload;
  final Widget? setup;
  const HistoryView({
    super.key,
    required this.revision,
    required this.sources,
    required this.source,
    required this.select,
    required this.reload,
    this.setup,
  });
  @override
  State<HistoryView> createState() => _HistoryState();
}

class _HistoryState extends State<HistoryView> {
  final query = TextEditingController();
  final scroll = ScrollController();
  Timer? wait;
  List<Item> items = [];
  DateTimeRange? range;
  bool starred = false, busy = false, more = false, changed = false;
  int sequence = 0;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    wait?.cancel();
    query.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(HistoryView old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      load();
    } else if (old.revision != widget.revision) {
      if (scroll.hasClients && scroll.offset > 32) {
        changed = true;
      } else {
        load();
      }
    }
  }

  Future<void> load({bool next = false}) async {
    final id = ++sequence;
    if (!next) {
      changed = false;
      if (scroll.hasClients && scroll.offset > 0) scroll.jumpTo(0);
    }
    setState(() => busy = true);
    try {
      final end = range?.end;
      final page = parse(
        await request('page', {
          'source': widget.source ?? '',
          'q': query.text,
          'star': starred,
          if (range != null) 'from': range!.start.millisecondsSinceEpoch,
          if (end != null)
            'to': DateTime(
              end.year,
              end.month,
              end.day + 1,
            ).millisecondsSinceEpoch,
          if (next && items.isNotEmpty) ...{
            'before': items.last['time'],
            'cursor': items.last['id'],
            'exclude': items.map((e) => e['entry']).toList(),
          },
        }),
      );
      if (mounted && sequence == id) {
        setState(() {
          items = next ? [...items, ...page] : page;
          more = page.length == 50;
        });
      }
    } on PlatformException catch (e) {
      if (mounted && e.code != 'locked') message(context, 'Geçmiş okunamadı.');
    } finally {
      if (mounted && sequence == id) setState(() => busy = false);
    }
  }

  Future<void> dates() async {
    if (range != null) {
      range = null;
      await load();
      return;
    }
    final now = DateTime.now();
    final result = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now,
      helpText: 'Tarih aralığı',
      saveText: 'Uygula',
      cancelText: 'Vazgeç',
      confirmText: 'Seç',
    );
    if (result != null && mounted) {
      range = result;
      await load();
    }
  }

  Future<void> open(Item row) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => Details(row)),
    );
    if (mounted) {
      await widget.reload();
      if (mounted) await load();
    }
  }

  Widget card(Item r) {
    final cs = Theme.of(context).colorScheme;
    final labels = [
      if (r['versions'] > 1) "${r['versions']} sürüm",
      if (r['older'] == true) 'Önceki eşleşme',
      if (r['removed'] > 0) 'Kaldırıldı',
      if (r['observed'] == true) 'Bağlantıda görüldü',
    ];
    return InkWell(
      onTap: () => open(r),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 15),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BadgeIcon(r['app'], r['source']),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          r['app'],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: cs.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (r['star'] == true)
                        Icon(Icons.star_rounded, size: 18, color: cs.primary),
                      if (r['picture'] == true)
                        const Icon(Icons.photo_outlined, size: 18),
                      const SizedBox(width: 6),
                      Text(
                        clock(r['time']),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  if (r['title'] != '')
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        r['title'],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  const SizedBox(height: 3),
                  Text(
                    r['body'] == '' ? 'Metin sağlanmadı' : r['body'],
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
                  ),
                  if (labels.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Text(
                        labels.join(' · '),
                        style: TextStyle(color: cs.primary, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (changed)
        TextButton.icon(
          onPressed: load,
          icon: const Icon(Icons.arrow_upward),
          label: const Text('Yeni kayıtları göster'),
        ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: load,
          child: CustomScrollView(
            controller: scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.list(
                  children: [
                    if (widget.setup != null) widget.setup!,
                    TextField(
                      controller: query,
                      maxLength: 256,
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: 'Arşivde ara',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: query.text.isEmpty
                            ? null
                            : IconButton(
                                onPressed: () {
                                  query.clear();
                                  load();
                                },
                                icon: const Icon(Icons.close),
                                tooltip: 'Aramayı sil',
                              ),
                      ),
                      onChanged: (_) {
                        wait?.cancel();
                        wait = Timer(const Duration(milliseconds: 300), load);
                      },
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          FilterChip(
                            selected: widget.source == null,
                            onSelected: (_) => widget.select(null),
                            label: const Text('Tümü'),
                          ),
                          IconButton(
                            tooltip: 'Favoriler',
                            icon: Icon(
                              starred
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                            ),
                            onPressed: () {
                              starred = !starred;
                              load();
                            },
                          ),
                          IconButton(
                            tooltip: 'Tarih aralığı',
                            icon: Icon(
                              range == null
                                  ? Icons.date_range_outlined
                                  : Icons.event_busy,
                            ),
                            onPressed: dates,
                          ),
                          for (final app in widget.sources)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                selected: widget.source == app['source'],
                                label: Text(app['app']),
                                onSelected: (v) =>
                                    widget.select(v ? app['source'] : null),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (range != null)
                      ActionChip(
                        label: Text(
                          '${day(range!.start.millisecondsSinceEpoch)} – ${day(range!.end.millisecondsSinceEpoch)} ×',
                        ),
                        onPressed: dates,
                      ),
                    if (busy) const LinearProgressIndicator(),
                    if (!busy && items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 30),
                        child: Center(
                          child: Text(
                            query.text.isEmpty && !starred && range == null
                                ? 'Henüz gösterilecek bildirim yok.'
                                : 'Eşleşme bulunamadı.',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                sliver: SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (c, i) {
                    final date = day(items[i]['time']);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (i == 0 || date != day(items[i - 1]['time']))
                          Padding(
                            padding: const EdgeInsets.only(top: 16, bottom: 4),
                            child: Text(
                              date,
                              style: Theme.of(c).textTheme.labelLarge,
                            ),
                          ),
                        card(items[i]),
                        const Divider(height: 1),
                      ],
                    );
                  },
                ),
              ),
              if (more)
                SliverToBoxAdapter(
                  child: TextButton(
                    onPressed: busy ? null : () => load(next: true),
                    child: const Text('Daha eski kayıtlar'),
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );
}

class Details extends StatefulWidget {
  final Item row;
  const Details(this.row, {super.key});
  @override
  State<Details> createState() => _DetailsState();
}

class _DetailsState extends State<Details> {
  List<Item> data = [];
  late bool star = widget.row['star'];
  bool more = false, loading = true;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool next = false}) async {
    try {
      final list = parse(
        await request('page', {
          'id': widget.row['entry'],
          if (next) ...{'before': data.last['time'], 'cursor': data.last['id']},
        }),
      );
      if (mounted) {
        setState(() {
          data = next ? [...data, ...list] : list;
          more = list.length == 50;
          loading = false;
        });
      }
    } on PlatformException {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> remove([Item? row]) async {
    if (!await confirm(
      context,
      row == null ? 'Bildirimi sil?' : 'Bu sürümü sil?',
      row == null
          ? 'Tüm sürümler kalıcı olarak silinecek.'
          : 'Yalnızca seçilen sürüm silinecek.',
    )) {
      return;
    }
    if (!mounted) return;
    try {
      await request('delete', {
        'scope': row == null ? 'entry' : 'version',
        'id': row?['id'] ?? widget.row['entry'],
      });
      if (!mounted) return;
      if (row == null || data.length == 1) {
        Navigator.pop(context);
      } else {
        await load();
      }
    } on PlatformException {
      if (mounted) message(context, 'Kayıt silinemedi.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return Scaffold(
      appBar: AppBar(
        title: Text(r['app']),
        actions: [
          IconButton(
            tooltip: 'Favori',
            onPressed: () async {
              try {
                await request('favorite', {'id': r['entry'], 'value': !star});
                if (mounted) setState(() => star = !star);
              } on PlatformException {
                if (context.mounted) {
                  message(context, 'Favori değiştirilemedi.');
                }
              }
            },
            icon: Icon(star ? Icons.star_rounded : Icons.star_outline),
          ),
          IconButton(
            tooltip: 'Tüm sürümleri sil',
            onPressed: remove,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView.builder(
          padding: const EdgeInsets.all(18),
          itemCount: data.length + 2,
          itemBuilder: (c, i) {
            if (i == 0) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r['source']),
                  if (loading) const LinearProgressIndicator(),
                  if (r['removed'] > 0)
                    Text("Bildirim kaldırıldı · ${stamp(r['removed'])}"),
                ],
              );
            }
            if (i > data.length) {
              return more
                  ? TextButton(
                      onPressed: () => load(next: true),
                      child: const Text('Önceki sürümler'),
                    )
                  : const SizedBox.shrink();
            }
            final d = data[i - 1];
            return Card(
              elevation: 0,
              margin: const EdgeInsets.only(top: 12),
              color: Theme.of(c).colorScheme.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 12, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            "${stamp(d['time'])} · ${d['observed'] == true
                                ? 'Bağlantıda görüldü'
                                : i == data.length && !more
                                ? 'İlk kayıt'
                                : 'Güncelleme'}",
                            style: Theme.of(c).textTheme.labelLarge,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Sürümü sil',
                          onPressed: () => remove(d),
                          icon: const Icon(
                            Icons.remove_circle_outline,
                            size: 19,
                          ),
                        ),
                      ],
                    ),
                    if (d['posted'] > 0 && d['posted'] != d['time'])
                      Text(
                        "Kaynak · ${stamp(d['posted'])}",
                        style: Theme.of(c).textTheme.bodySmall,
                      ),
                    SelectableText(
                      d['title'],
                      style: Theme.of(c).textTheme.titleMedium,
                    ),
                    SelectableText(
                      d['body'] == '' ? 'Metin sağlanmadı' : d['body'],
                    ),
                    if (d['picture'] == true)
                      FutureBuilder<Uint8List?>(
                        future: channel.invokeMethod<Uint8List>('picture', {
                          'id': d['id'],
                        }),
                        builder: (c, s) => s.hasData
                            ? Padding(
                                padding: const EdgeInsets.only(top: 10),
                                child: Image.memory(
                                  s.data!,
                                  errorBuilder: (_, _, _) =>
                                      const Text('Görsel açılamadı.'),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
