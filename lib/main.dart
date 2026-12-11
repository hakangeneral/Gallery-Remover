import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

void main() => runApp(const GaleriTemizleApp());

const kBg = Color(0xFF0B0E17);
const kPanel = Color(0xFF151A28);
const kNeon = Color(0xFF00E5FF);
const kPink = Color(0xFFFF2BD6);
const kNeonSoft = Color(0x4D00E5FF);

class GaleriTemizleApp extends StatelessWidget {
  const GaleriTemizleApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Galeri Temizle',
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: kBg,
        appBarTheme: const AppBarTheme(backgroundColor: kBg, foregroundColor: Colors.white, centerTitle: false, elevation: 0),
        cardTheme: CardThemeData(color: kPanel, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: kNeonSoft))),
        snackBarTheme: const SnackBarThemeData(backgroundColor: kPanel, contentTextStyle: TextStyle(color: Colors.white)),
        colorScheme: const ColorScheme.dark(
          primary: kNeon,
          secondary: kPink,
          surface: kPanel,
        ),
      ),
      home: const HomePage(),
    );
  }
}

// ───────────────────────── Tarama mantığı ─────────────────────────

class ScanResult {
  final List<AssetEntity> screenshots;
  final List<List<AssetEntity>> duplicates;
  ScanResult(this.screenshots, this.duplicates);
}

bool isScreenshot(AssetEntity a) {
  final p = (a.relativePath ?? '').toLowerCase();
  final t = (a.title ?? '').toLowerCase();
  return p.contains('screenshot') ||
      p.contains('ekran görüntü') ||
      p.contains('ekran goruntu') ||
      t.startsWith('screenshot') ||
      t.startsWith('ekran görüntü');
}

int hamming(int a, int b) {
  var x = a ^ b;
  var c = 0;
  while (x != 0) {
    x &= x - 1;
    c++;
  }
  return c;
}

/// 64 bitlik "difference hash": küçük resmi 9x8'e indirip komşu piksel
/// parlaklıklarını karşılaştırır. Aynı/çok benzer fotoğraflar aynı hash'i verir.
Future<int?> dHash(AssetEntity a) async {
  try {
    final bytes = await a.thumbnailDataWithSize(const ThumbnailSize(64, 64));
    if (bytes == null) return null;
    final codec =
        await ui.instantiateImageCodec(bytes, targetWidth: 9, targetHeight: 8);
    final frame = await codec.getNextFrame();
    final data =
        await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    frame.image.dispose();
    codec.dispose();
    if (data == null || data.lengthInBytes < 9 * 8 * 4) return null;

    int gray(int x, int y) {
      final i = (y * 9 + x) * 4;
      return data.getUint8(i) * 299 +
          data.getUint8(i + 1) * 587 +
          data.getUint8(i + 2) * 114;
    }

    // Düz renkli (kontrastsız) görselleri atla: yanlış eşleşme üretirler.
    var lo = 1 << 30, hi = 0;
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 9; x++) {
        final g = gray(x, y);
        if (g < lo) lo = g;
        if (g > hi) hi = g;
      }
    }
    if (hi - lo < 20000) return null;

    var h = 0;
    for (var y = 0; y < 8; y++) {
      for (var x = 0; x < 8; x++) {
        h = (h << 1) | (gray(x, y) > gray(x + 1, y) ? 1 : 0);
      }
    }
    return h;
  } catch (_) {
    return null;
  }
}

Future<ScanResult> scanGallery(
    void Function(int done, int total) onProgress) async {
  final paths = await PhotoManager.getAssetPathList(
    type: RequestType.image,
    onlyAll: true,
  );
  if (paths.isEmpty) return ScanResult([], []);

  final all = paths.first;
  final count = await all.assetCountAsync;
  final assets = <AssetEntity>[];
  const page = 300;
  for (var i = 0; i * page < count; i++) {
    assets.addAll(await all.getAssetListPaged(page: i, size: page));
  }

  final screenshots = assets.where(isScreenshot).toList();

  // Hash hesapla (8'erli paralel)
  final hashes = <String, int>{};
  var done = 0;
  for (var i = 0; i < assets.length; i += 8) {
    final chunk = assets.sublist(i, math.min(i + 8, assets.length));
    final res = await Future.wait(chunk.map(dHash));
    for (var j = 0; j < chunk.length; j++) {
      final h = res[j];
      if (h != null) hashes[chunk[j].id] = h;
    }
    done += chunk.length;
    onProgress(done, assets.length);
  }

  // Aynı boyuttaki fotoğrafları grupla, içinde benzerleri bul
  final buckets = <String, List<AssetEntity>>{};
  for (final a in assets) {
    if (hashes.containsKey(a.id)) {
      buckets.putIfAbsent('${a.width}x${a.height}', () => []).add(a);
    }
  }

  final groups = <List<AssetEntity>>[];
  for (final b in buckets.values) {
    final used = <String>{};
    for (var i = 0; i < b.length; i++) {
      if (used.contains(b[i].id)) continue;
      final g = <AssetEntity>[b[i]];
      for (var j = i + 1; j < b.length; j++) {
        if (used.contains(b[j].id)) continue;
        if (hamming(hashes[b[i].id]!, hashes[b[j].id]!) <= 2) g.add(b[j]);
      }
      if (g.length > 1) {
        used.addAll(g.map((e) => e.id));
        g.sort((a, b) => a.createDateTime.compareTo(b.createDateTime));
        groups.add(g);
      }
    }
  }
  groups.sort((a, b) => b.length.compareTo(a.length));

  return ScanResult(screenshots, groups);
}

// ───────────────────────── Arayüz ─────────────────────────

enum Phase { intro, scanning, done, denied }

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Phase phase = Phase.intro;
  int done = 0, total = 0;
  ScanResult? result;
  final Set<String> selected = {};

  Future<void> start() async {
    final ps = await PhotoManager.requestPermissionExtend();
    if (!ps.hasAccess) {
      setState(() => phase = Phase.denied);
      return;
    }
    setState(() {
      phase = Phase.scanning;
      done = 0;
      total = 0;
      selected.clear();
    });
    final r = await scanGallery((d, t) {
      if (mounted) {
        setState(() {
          done = d;
          total = t;
        });
      }
    });
    if (!mounted) return;
    // Yinelenen gruplarda en eskisi kalır, diğerleri önceden seçilir.
    for (final g in r.duplicates) {
      for (final a in g.skip(1)) {
        selected.add(a.id);
      }
    }
    setState(() {
      result = r;
      phase = Phase.done;
    });
  }

  void toggle(String id) {
    setState(() {
      if (!selected.remove(id)) selected.add(id);
    });
  }

  Future<void> deleteSelected() async {
    if (selected.isEmpty || result == null) return;
    final all = [...result!.screenshots, ...result!.duplicates.expand((g) => g)];
    final targets = all.where((a) => selected.contains(a.id)).toList();
    await deleteAssets(targets, 'Seçili fotoğraflar');
  }

  Future<void> deleteAssets(List<AssetEntity> assets, String heading) async {
    final ids = assets.map((a) => a.id).toSet().toList();
    if (ids.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kPanel,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: const BorderSide(color: kNeonSoft)),
        title: Text('$heading silinsin mi?'),
        content: Text('${ids.length} fotoğraf silinecek. Bu işlem Android sistem onayı da isteyebilir.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Vazgeç')),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: kPink, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Sil'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final deleted = (await PhotoManager.editor.deleteWithIds(ids)).toSet();
    if (!mounted) return;
    setState(() {
      final r = result!;
      r.screenshots.removeWhere((a) => deleted.contains(a.id));
      for (final g in r.duplicates) {
        g.removeWhere((a) => deleted.contains(a.id));
      }
      r.duplicates.removeWhere((g) => g.length < 2);
      selected.removeAll(deleted);
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text(deleted.isEmpty ? 'Fotoğraf silinmedi.' : '${deleted.length} fotoğraf silindi.'),
    ));
  }

  void preview(AssetEntity a) {
    showDialog(
      context: context,
      barrierColor: Colors.black,
      builder: (dialogContext) => Dialog.fullscreen(
        backgroundColor: const Color(0xFF03050A),
        child: FutureBuilder<Uint8List?>(
          future: a.thumbnailDataWithSize(const ThumbnailSize(2400, 2400)),
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (bytes == null)
                  const Center(child: CircularProgressIndicator(color: kNeon))
                else
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.pop(dialogContext),
                    child: InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 5,
                      child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
                    ),
                  ),
                Positioned(
                  top: MediaQuery.of(context).padding.top + 12,
                  right: 14,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(30), border: Border.all(color: kNeonSoft)),
                    child: IconButton(
                      tooltip: 'Kapat',
                      onPressed: () => Navigator.pop(dialogContext),
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: MediaQuery.of(context).padding.bottom + 18,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(24), border: Border.all(color: kNeonSoft)),
                        child: Text('${a.width} × ${a.height}  •  ${_fmt(a.createDateTime)}  •  Kapatmak için dokun', style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  String _fmt(DateTime d) =>
      '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

  @override
  Widget build(BuildContext context) {
    switch (phase) {
      case Phase.intro:
        return _centered(
          icon: Icons.auto_delete_rounded,
          title: 'Galeri Temizle',
          text:
              'Ekran görüntülerini ve benzer fotoğrafları bul. Önizle, işaretle ve gereksizleri güvenle temizle.',
          button: 'Taramayı başlat',
          onPressed: start,
        );
      case Phase.denied:
        return _centered(
          icon: Icons.lock_outline,
          title: 'İzin gerekli',
          text: 'Galerini tarayabilmem için fotoğraflara erişim izni vermelisin.',
          button: 'Ayarları aç',
          onPressed: PhotoManager.openSetting,
        );
      case Phase.scanning:
        return Scaffold(
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LinearProgressIndicator(
                      value: total == 0 ? null : done / total,
                      color: kNeon,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(8)),
                  const SizedBox(height: 16),
                  const SizedBox(height: 10),
                  const Icon(Icons.auto_awesome, color: kNeon, size: 30),
                  const SizedBox(height: 10),
                  Text(total == 0
                      ? 'Fotoğraflar listeleniyor…'
                      : '$done / $total fotoğraf analiz ediliyor', style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        );
      case Phase.done:
        return _buildDone();
    }
  }

  Widget _centered({
    required IconData icon,
    required String title,
    required String text,
    required String button,
    required VoidCallback onPressed,
  }) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(center: Alignment(0, -0.35), radius: 1.15, colors: [Color(0xFF17253B), kBg]),
        ),
        child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 84, color: kNeon),
              const SizedBox(height: 16),
              Text(title,
                  style: const TextStyle(
                      fontSize: 28, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Text(text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, height: 1.4)),
              const SizedBox(height: 28),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                    backgroundColor: kNeon,
                    foregroundColor: Colors.black,
                    minimumSize: const Size(240, 54),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                    elevation: 8,
                    shadowColor: kNeonSoft),
                onPressed: onPressed,
                icon: const Icon(Icons.auto_awesome),
                label: Text(button),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildDone() {
    final r = result!;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: kBg,
          title: const Text('Galeri Temizle'),
          actions: [
            IconButton(
                tooltip: 'Yeniden tara',
                onPressed: start,
                icon: const Icon(Icons.refresh)),
          ],
          bottom: TabBar(
            labelColor: kNeon,
            unselectedLabelColor: Colors.white60,
            isScrollable: true,
            tabAlignment: TabAlignment.center,
            indicatorColor: kNeon,
            tabs: [
              Tab(text: 'Ekran görüntüleri (${r.screenshots.length})'),
              Tab(text: 'Yinelenenler (${r.duplicates.length})'),
            ],
          ),
        ),
        body: TabBarView(children: [_buildShots(r), _buildDups(r)]),
        bottomNavigationBar: selected.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: kPink,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(52),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                          onPressed: deleteSelected,
                          icon: const Icon(Icons.delete_outline),
                          label: Text('Seçilenleri sil (${selected.length})'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: 'Tüm işaretleri kaldır',
                        onPressed: () => setState(() => selected.clear()),
                        icon: const Icon(Icons.deselect),
                        style: IconButton.styleFrom(minimumSize: const Size(52, 52), foregroundColor: kNeon, backgroundColor: kPanel),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildShots(ScanResult r) {
    if (r.screenshots.isEmpty) {
      return const Center(child: Text('Ekran görüntüsü bulunamadı 🎉'));
    }
    final ids = r.screenshots.map((a) => a.id).toList();
    final allSel = ids.every(selected.contains);
    return Column(
      children: [
        _actionStrip(
          countLabel: '${ids.length} ekran görüntüsü',
          allSelected: allSel,
          onSelectAll: () => setState(() => selected.addAll(ids)),
          onClear: () => setState(() => selected.clear()),
          onDeleteAll: () => deleteAssets(r.screenshots, 'Tüm ekran görüntüleri'),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(4),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: 0.62,
            ),
            itemCount: r.screenshots.length,
            itemBuilder: (_, i) {
              final a = r.screenshots[i];
              return Tile(
                key: ValueKey(a.id),
                asset: a,
                selected: selected.contains(a.id),
                onTap: () => preview(a),
                onLongPress: () => toggle(a.id),
                onSelect: () => toggle(a.id),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildDups(ScanResult r) {
    if (r.duplicates.isEmpty) {
      return const Center(child: Text('Yinelenen fotoğraf bulunamadı 🎉'));
    }
    final copies = r.duplicates.expand((g) => g.skip(1)).toList();
    final copyIds = copies.map((a) => a.id).toList();
    final allCopiesSelected = copyIds.isNotEmpty && copyIds.every(selected.contains);
    return Column(
      children: [
        _actionStrip(
          countLabel: '${r.duplicates.length} grup · ${copies.length} kopya',
          allSelected: allCopiesSelected,
          onSelectAll: () => setState(() => selected.addAll(copyIds)),
          onClear: () => setState(() => selected.clear()),
          onDeleteAll: () => deleteAssets(copies, 'Tüm yinelenen kopyalar'),
        ),
        Expanded(child: ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
      itemCount: r.duplicates.length,
      itemBuilder: (_, gi) {
        final g = r.duplicates[gi];
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: kPanel,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: kNeonSoft),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 6),
                child: Text('Grup ${gi + 1} · ${g.length} fotoğraf',
                    style: const TextStyle(color: Colors.white70)),
              ),
              SizedBox(
                height: 130,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: g.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final a = g[i];
                    return SizedBox(
                      width: 100,
                      child: Tile(
                        key: ValueKey(a.id),
                        asset: a,
                        badge: i == 0 ? 'Orijinal' : null,
                        selected: selected.contains(a.id),
                        onTap: () => preview(a),
                        onLongPress: () => toggle(a.id),
                        onSelect: () => toggle(a.id),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    )),
      ],
    );
  }

  Widget _actionStrip({
    required String countLabel,
    required bool allSelected,
    required VoidCallback onSelectAll,
    required VoidCallback onClear,
    required VoidCallback onDeleteAll,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF171F32), Color(0xFF111827)]),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kNeonSoft),
        boxShadow: const [BoxShadow(color: Color(0x1600E5FF), blurRadius: 16)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(countLabel, style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            runSpacing: 2,
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton.icon(onPressed: onSelectAll, icon: const Icon(Icons.select_all, size: 18), label: Text(allSelected ? 'Hepsi işaretli' : 'Tümünü seç')),
              TextButton.icon(onPressed: onClear, icon: const Icon(Icons.deselect, size: 18), label: const Text('İşareti kaldır')),
              TextButton.icon(
                onPressed: onDeleteAll,
                style: TextButton.styleFrom(foregroundColor: const Color(0xFFFF6B8A)),
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: const Text('Hepsini sil'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Küçük bileşenler ─────────────────────────

class Tile extends StatelessWidget {
  final AssetEntity asset;
  final bool selected;
  final String? badge;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onSelect;

  const Tile({
    super.key,
    required this.asset,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onSelect,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Thumb(key: ValueKey('t${asset.id}'), asset: asset),
            if (selected) Container(color: kNeonSoft),
            if (selected)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(color: kNeon, width: 2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            Positioned(
              top: 2,
              right: 2,
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: selected ? 'İşareti kaldır' : 'Fotoğrafı işaretle',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                  onPressed: onSelect,
                  icon: Icon(selected ? Icons.check_circle : Icons.circle_outlined, color: selected ? kNeon : Colors.white, size: 23),
                ),
              ),
            ),
            Positioned(
              right: 7,
              bottom: 7,
              child: Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20), border: Border.all(color: kNeonSoft)),
                child: const Icon(Icons.zoom_in, color: kNeon, size: 18),
              ),
            ),
            if (badge != null)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(6)),
                  child: Text(badge!, style: const TextStyle(fontSize: 11)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class Thumb extends StatefulWidget {
  final AssetEntity asset;
  const Thumb({super.key, required this.asset});
  @override
  State<Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<Thumb> {
  late final Future<Uint8List?> future =
      widget.asset.thumbnailDataWithSize(const ThumbnailSize(300, 300));

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: future,
      builder: (c, s) {
        final d = s.data;
        if (d == null) return Container(color: kPanel);
        return Image.memory(d, fit: BoxFit.cover, gaplessPlayback: true);
      },
    );
  }
}
