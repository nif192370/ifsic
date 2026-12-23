import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

const MethodChannel _homeWidgetChannel = MethodChannel('com.ifsic.app/home_widget');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  runApp(const IfsicApp());
}

class IfsicApp extends StatelessWidget {
  const IfsicApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ifsic',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A0A0D),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFFD9F99D),
          secondary: Color(0xFF6EE7B7),
          surface: Color(0xFF14141A),
        ),
        fontFamily: 'Roboto',
      ),
      home: const IfsicHomePage(),
    );
  }
}

class TrackItem {
  final String id;
  final String title;
  final String artist;
  final String album;
  final String genre;
  final Duration duration;
  final List<Color> gradient;
  final String? audioUrl;
  final String? localPath;
  final String? coverUrl;
  bool liked;

  TrackItem({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.genre,
    required this.duration,
    required this.gradient,
    this.audioUrl,
    this.localPath,
    this.coverUrl,
    this.liked = false,
  });

  String? get playableSource {
    if (localPath != null && localPath!.trim().isNotEmpty) {
      return localPath!.trim();
    }
    if (audioUrl != null && audioUrl!.trim().isNotEmpty) {
      return audioUrl!.trim();
    }
    return null;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'genre': genre,
      'durationMs': duration.inMilliseconds,
      'gradient': gradient.map((c) => c.value).toList(),
      'audioUrl': audioUrl,
      'localPath': localPath,
      'coverUrl': coverUrl,
      'liked': liked,
    };
  }

  factory TrackItem.fromJson(Map<String, dynamic> json) {
    final rawColors = (json['gradient'] as List<dynamic>?)
            ?.map((v) => Color((v as num).toInt()))
            .toList() ??
        const [Color(0xFF1E1B4B), Color(0xFF4338CA)];
    return TrackItem(
      id: json['id']?.toString() ?? UniqueKey().toString(),
      title: json['title']?.toString() ?? 'Untitled',
      artist: json['artist']?.toString() ?? 'Local Music',
      album: json['album']?.toString() ?? 'Library',
      genre: json['genre']?.toString() ?? 'Local',
      duration: Duration(
        milliseconds: ((json['durationMs'] as num?) ?? 180000).toInt(),
      ),
      gradient: rawColors.length >= 2
          ? rawColors
          : const [Color(0xFF1E1B4B), Color(0xFF4338CA)],
      audioUrl: json['audioUrl']?.toString(),
      localPath: json['localPath']?.toString(),
      coverUrl: json['coverUrl']?.toString(),
      liked: json['liked'] == true,
    );
  }
}

class AlbumPlaylist {
  final String id;
  String name;
  final List<TrackItem> tracks;

  AlbumPlaylist({
    required this.id,
    required this.name,
    required this.tracks,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'tracks': tracks.map((t) => t.toJson()).toList(),
    };
  }

  factory AlbumPlaylist.fromJson(Map<String, dynamic> json) {
    final rawTracks = (json['tracks'] as List<dynamic>?) ?? const [];
    return AlbumPlaylist(
      id: json['id']?.toString() ?? UniqueKey().toString(),
      name: json['name']?.toString() ?? 'Album',
      tracks: rawTracks
          .whereType<Map<String, dynamic>>()
          .map(TrackItem.fromJson)
          .toList(),
    );
  }
}

class IfsicHomePage extends StatefulWidget {
  const IfsicHomePage({super.key});

  @override
  State<IfsicHomePage> createState() => _IfsicHomePageState();
}

class _IfsicHomePageState extends State<IfsicHomePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const String _tiktokHandle = '@niff_s10';
  static const String _tiktokUrl = 'https://www.tiktok.com/@niff_s10';
  static const String _instagramHandle = '@nif_hehe';
  static const String _instagramUrl = 'https://www.instagram.com/nif_hehe';
  static const String _whatsappChannelUrl =
      'https://whatsapp.com/channel/0029VbEGhws6GcG953jopP31';

  late final AudioPlayer _player;
  final List<StreamSubscription<dynamic>> _playerSubscriptions = [];

  int _currentTabIndex = 0;
  bool _showSplash = true;
  double _splashOpacity = 1.0;
  double _splashScale = 0.92;

  /// Language code: 'id' for Indonesian, 'en' for English.
  String _lang = 'id';
  bool get _isId => _lang == 'id';

  /// Helper to pick localized text cleanly based on `_lang`.
  String _t(String idText, String enText) => _isId ? idText : enText;

  /// Imported/saved user tracks displayed in Home & Library.
  final List<TrackItem> _tracks = [];

  /// Custom named albums/playlists created by the user.
  final List<AlbumPlaylist> _playlists = [];

  /// Play frequency counter per track id for frequent play history.
  final Map<String, int> _playCountById = {};

  /// Recent play history order (most recent first).
  final List<String> _recentTrackIds = [];

  TrackItem? _activeTrack;
  int _currentTrackIdx = 0;
  bool _isPlaying = false;
  bool _isBuffering = false;
  Duration _position = Duration.zero;
  Duration _totalDuration = const Duration(minutes: 3);
  double _playbackSpeed = 1.0;

  Timer? _sleepTimer;
  Duration? _sleepRemaining;

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  late final AnimationController _ambientController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player = AudioPlayer();

    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();

    _setupPlayerListeners();
    _setupHomeWidgetActionHandler();
    unawaited(_loadPersistedData());
    unawaited(_syncHomeWidget());

    Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() {
        _splashScale = 1.0;
      });
    });

    Timer(const Duration(milliseconds: 1450), () {
      if (!mounted) return;
      setState(() {
        _splashOpacity = 0.0;
      });
      Timer(const Duration(milliseconds: 450), () {
        if (!mounted) return;
        setState(() {
          _showSplash = false;
        });
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Keep playback running smoothly across background/foreground transitions.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(_savePersistedData());
    }
  }

  void _setupPlayerListeners() {
    _playerSubscriptions.add(
      _player.playingStream.listen((playing) {
        if (!mounted) return;
        setState(() {
          _isPlaying = playing;
        });
        unawaited(_syncHomeWidget());
      }),
    );

    _playerSubscriptions.add(
      _player.playerStateStream.listen((state) {
        if (!mounted) return;
        final processing = state.processingState;
        setState(() {
          _isBuffering = processing == ProcessingState.loading ||
              processing == ProcessingState.buffering;
          if (processing == ProcessingState.completed) {
            _isPlaying = false;
            _position = Duration.zero;
            unawaited(_playNextTrack());
          }
        });
      }),
    );

    _playerSubscriptions.add(
      _player.positionStream.listen((pos) {
        if (!mounted) return;
        setState(() {
          _position = pos;
        });
      }),
    );

    _playerSubscriptions.add(
      _player.durationStream.listen((dur) {
        if (!mounted || dur == null || dur <= Duration.zero) return;
        setState(() {
          _totalDuration = dur;
        });
      }),
    );
  }

  /// Handles button actions triggered from the Android Home Screen widget
  /// (previous track, play/pause toggle, and next track).
  void _setupHomeWidgetActionHandler() {
    _homeWidgetChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'previous':
          await _playPreviousTrack();
          break;
        case 'playPause':
          if (_isPlaying) {
            await _player.pause();
          } else {
            final current =
                _activeTrack ?? (_tracks.isNotEmpty ? _tracks.first : null);
            if (current != null) {
              if (_activeTrack == null) {
                await _playTrack(current);
              } else {
                await _player.play();
              }
            }
          }
          await _syncHomeWidget();
          break;
        case 'next':
          await _playNextTrack();
          break;
        default:
          break;
      }
    });
  }

  Future<File?> _getStorageFile() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      return File('${dir.path}/ifsic_library_v1.json');
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadPersistedData() async {
    try {
      final file = await _getStorageFile();
      if (file == null || !await file.exists()) return;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;

      final savedLang = decoded['lang']?.toString();
      final savedTracks = ((decoded['tracks'] as List<dynamic>?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(TrackItem.fromJson)
          .where((t) =>
              t.localPath == null ||
              t.localPath!.isEmpty ||
              File(t.localPath!).existsSync())
          .toList();

      final savedPlaylists =
          ((decoded['playlists'] as List<dynamic>?) ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(AlbumPlaylist.fromJson)
              .toList();

      final savedCounts = <String, int>{};
      if (decoded['playCounts'] is Map) {
        (decoded['playCounts'] as Map).forEach((k, v) {
          savedCounts[k.toString()] = ((v as num?) ?? 0).toInt();
        });
      }

      final savedRecent = ((decoded['recentTrackIds'] as List<dynamic>?) ??
              const [])
          .map((e) => e.toString())
          .toList();

      if (!mounted) return;
      setState(() {
        if (savedLang == 'id' || savedLang == 'en') {
          _lang = savedLang!;
        }
        _tracks
          ..clear()
          ..addAll(savedTracks);
        _playlists
          ..clear()
          ..addAll(savedPlaylists);
        _playCountById
          ..clear()
          ..addAll(savedCounts);
        _recentTrackIds
          ..clear()
          ..addAll(savedRecent);

        if (_tracks.isNotEmpty && _activeTrack == null) {
          _activeTrack = _tracks.first;
          _currentTrackIdx = 0;
          _totalDuration = _tracks.first.duration;
        }
      });
    } catch (_) {
      // Ignore corrupt cache and start cleanly.
    }
  }

  Future<void> _savePersistedData() async {
    try {
      final file = await _getStorageFile();
      if (file == null) return;
      final payload = {
        'lang': _lang,
        'tracks': _tracks.map((t) => t.toJson()).toList(),
        'playlists': _playlists.map((p) => p.toJson()).toList(),
        'playCounts': _playCountById,
        'recentTrackIds': _recentTrackIds,
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {
      // Safe fallback when storage is unavailable.
    }
  }

  void _toggleLanguage() {
    setState(() {
      _lang = _isId ? 'en' : 'id';
    });
    unawaited(_savePersistedData());
    _showToast(
      _t('Bahasa diubah ke Indonesia', 'Language switched to English'),
    );
  }

  /// Clears play counts and recent play history, then saves locally.
  Future<void> _clearPlayHistory() async {
    setState(() {
      _playCountById.clear();
      _recentTrackIds.clear();
    });
    await _savePersistedData();
    _showToast(
      _t('Riwayat musik dihapus.', 'Play history cleared.'),
    );
  }

  String _formatDuration(Duration d) {
    final safe = d.isNegative ? Duration.zero : d;
    final mins = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (safe.inHours > 0) {
      return '${safe.inHours}:$mins:$secs';
    }
    return '$mins:$secs';
  }

  void _showToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1C1C26),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: Colors.white.withOpacity(0.14)),
          ),
        ),
      );
  }

  Future<void> _pickAndImportAudio() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.audio,
      );
      if (result == null || result.isEmpty) return;

      final List<TrackItem> newlyImported = [];
      final gradients = const [
        [Color(0xFF1E1B4B), Color(0xFF4338CA)],
        [Color(0xFF064E3B), Color(0xFF059669)],
        [Color(0xFF4C1D95), Color(0xFFDB2777)],
        [Color(0xFF7C2D12), Color(0xFFEA580C)],
        [Color(0xFF0F172A), Color(0xFF0284C7)],
      ];

      for (final file in result) {
        final rawPath = file.path;
        if (rawPath == null || rawPath.trim().isEmpty) continue;
        final srcFile = File(rawPath);
        if (!await srcFile.exists()) continue;

        final cleanName = file.name.replaceAll(
          RegExp(r'\.(mp3|wav|m4a|aac|ogg|flac|opus)$', caseSensitive: false),
          '',
        );

        String storedPath = rawPath;
        try {
          final appDir = await getApplicationDocumentsDirectory();
          final audioDir = Directory('${appDir.path}/imported_audio');
          if (!await audioDir.exists()) {
            await audioDir.create(recursive: true);
          }
          final safeFileName =
              '${DateTime.now().millisecondsSinceEpoch}_${file.name.replaceAll(RegExp(r'[^\w\.-]'), '_')}';
          final copied = await srcFile.copy('${audioDir.path}/$safeFileName');
          storedPath = copied.path;
        } catch (_) {
          // Keep original path if copy fails.
        }

        final alreadyExists = _tracks.any(
          (t) =>
              t.localPath == storedPath ||
              t.localPath == rawPath ||
              t.title.toLowerCase() == cleanName.toLowerCase(),
        );
        if (alreadyExists) continue;

        final colorPair = gradients[_tracks.length % gradients.length];
        newlyImported.add(
          TrackItem(
            id: 'local_${DateTime.now().microsecondsSinceEpoch}_${newlyImported.length}',
            title: cleanName.trim().isEmpty ? _t('Lagu Lokal', 'Local Track') : cleanName.trim(),
            artist: _t('Musik Saya', 'My Music'),
            album: _t('Beranda', 'Home'),
            genre: _t('Lokal', 'Local'),
            duration: const Duration(minutes: 3, seconds: 15),
            gradient: colorPair,
            localPath: storedPath,
          ),
        );
      }

      if (newlyImported.isEmpty) {
        _showToast(
          _t(
            'Tidak ada musik baru yang ditambahkan.',
            'No new music files were added.',
          ),
        );
        return;
      }

      setState(() {
        // Imported tracks go directly to Home/Library list first, not auto-added to albums.
        _tracks.insertAll(0, newlyImported);
        if (_activeTrack == null) {
          _activeTrack = _tracks.first;
          _currentTrackIdx = 0;
          _totalDuration = _tracks.first.duration;
        }
      });

      await _savePersistedData();
      _showToast(
        _t(
          '${newlyImported.length} musik ditambahkan ke Beranda.',
          '${newlyImported.length} track(s) added to Home.',
        ),
      );
    } catch (_) {
      _showToast(
        _t(
          'Gagal memilih file musik. Periksa izin penyimpanan ya.',
          'Failed to pick audio files. Please check storage permission.',
        ),
      );
    }
  }

  Future<void> _playTrack(TrackItem track, {int? index}) async {
    final source = track.playableSource;
    if (source == null) {
      _showToast(
        _t('Sumber audio tidak tersedia.', 'Audio source is unavailable.'),
      );
      return;
    }

    final resolvedIdx = index ??
        _tracks.indexWhere((t) => t.id == track.id).clamp(0, math.max(0, _tracks.length - 1));

    setState(() {
      _activeTrack = track;
      _currentTrackIdx = resolvedIdx;
      _position = Duration.zero;
      _totalDuration = track.duration;
      _isBuffering = true;
      _playCountById[track.id] = (_playCountById[track.id] ?? 0) + 1;
      _recentTrackIds.remove(track.id);
      _recentTrackIds.insert(0, track.id);
      if (_recentTrackIds.length > 25) {
        _recentTrackIds.removeLast();
      }
    });

    unawaited(_savePersistedData());

    try {
      if (source.startsWith('http://') || source.startsWith('https://')) {
        await _player.setAudioSource(
          AudioSource.uri(Uri.parse(source)),
        );
      } else {
        await _player.setAudioSource(
          AudioSource.file(source),
        );
      }
      await _player.setSpeed(_playbackSpeed);
      await _player.play();
      await _syncHomeWidget();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isBuffering = false;
        _isPlaying = false;
      });
      _showToast(
        _t(
          'Gagal memutar "${track.title}".',
          'Could not play "${track.title}".',
        ),
      );
    }
  }

  Future<void> _playNextTrack() async {
    if (_tracks.isEmpty) return;
    final nextIdx = (_currentTrackIdx + 1) % _tracks.length;
    await _playTrack(_tracks[nextIdx], index: nextIdx);
  }

  /// Plays the previous track in `_tracks` (wrapping around to the last item).
  Future<void> _playPreviousTrack() async {
    if (_tracks.isEmpty) return;
    final prevIdx = (_currentTrackIdx - 1 + _tracks.length) % _tracks.length;
    await _playTrack(_tracks[prevIdx], index: prevIdx);
  }

  Future<void> _syncHomeWidget() async {
    try {
      final track = _activeTrack ?? (_tracks.isNotEmpty ? _tracks.first : null);
      await _homeWidgetChannel.invokeMethod('updateWidget', {
        'title': track?.title ?? 'Ifsic',
        'artist': track?.artist ?? '',
        'isPlaying': _isPlaying,
      });
    } catch (_) {
      // Safe fallback when native Android widget receiver is not registered yet.
    }
  }

  Future<void> _cycleSpeed() async {
    final speeds = [0.75, 1.0, 1.25, 1.5];
    final currentIdx = speeds.indexWhere((s) => (s - _playbackSpeed).abs() < 0.01);
    final nextSpeed = speeds[(currentIdx + 1) % speeds.length];
    setState(() => _playbackSpeed = nextSpeed);
    try {
      await _player.setSpeed(nextSpeed);
    } catch (_) {}
    _showToast(
      _t('Kecepatan: ${nextSpeed}x', 'Speed: ${nextSpeed}x'),
    );
  }

  void _setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    if (duration == null) {
      setState(() => _sleepRemaining = null);
      _showToast(_t('Sleep timer dimatikan.', 'Sleep timer turned off.'));
      return;
    }
    setState(() => _sleepRemaining = duration);
    _showToast(
      _t(
        'Sleep timer aktif: ${duration.inMinutes} menit.',
        'Sleep timer set: ${duration.inMinutes} min.',
      ),
    );
    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      final rem = _sleepRemaining;
      if (rem == null) {
        timer.cancel();
        return;
      }
      if (rem.inSeconds <= 1) {
        timer.cancel();
        try {
          await _player.pause();
        } catch (_) {}
        if (!mounted) return;
        setState(() {
          _sleepRemaining = null;
          _isPlaying = false;
        });
        _showToast(
          _t('Waktunya istirahat — musik dijeda.', 'Time to rest — playback paused.'),
        );
      } else {
        if (!mounted) return;
        setState(() => _sleepRemaining = rem - const Duration(seconds: 1));
      }
    });
  }

  void _showSleepTimerSheet() {
    final options = [
      const Duration(minutes: 15),
      const Duration(minutes: 30),
      const Duration(minutes: 45),
      const Duration(minutes: 60),
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14141B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _t('Sleep Timer', 'Sleep Timer'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _sleepRemaining != null
                    ? _t(
                        'Sisa waktu: ${_formatDuration(_sleepRemaining!)}',
                        'Remaining: ${_formatDuration(_sleepRemaining!)}',
                      )
                    : _t(
                        'Jeda musik otomatis setelah waktu tertentu.',
                        'Automatically pause playback after a set duration.',
                      ),
                style: const TextStyle(fontSize: 12, color: Colors.white60),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: options.map((d) {
                  return ActionChip(
                    label: Text('${d.inMinutes} ${_t('menit', 'min')}'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _setSleepTimer(d);
                    },
                  );
                }).toList(),
              ),
              if (_sleepRemaining != null) ...[
                const SizedBox(height: 12),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _setSleepTimer(null);
                  },
                  icon: const Icon(Icons.close, color: Colors.redAccent),
                  label: Text(
                    _t('Matikan Timer', 'Turn Off Timer'),
                    style: const TextStyle(color: Colors.redAccent),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// Creates a new custom named album.
  Future<void> _showCreateAlbumDialog() async {
    final controller = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF16161F),
          title: Text(_t('Buat Album Baru', 'Create New Album')),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(
              hintText: _t('Masukkan nama album...', 'Enter album name...'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(_t('Batal', 'Cancel')),
            ),
            FilledButton(
              onPressed: () {
                final name = controller.text.trim();
                if (name.isEmpty) {
                  _showToast(
                    _t('Kasih nama albumnya dulu ya.', 'Please enter an album name.'),
                  );
                  return;
                }
                setState(() {
                  _playlists.insert(
                    0,
                    AlbumPlaylist(
                      id: 'album_${DateTime.now().microsecondsSinceEpoch}',
                      name: name,
                      tracks: [],
                    ),
                  );
                });
                unawaited(_savePersistedData());
                Navigator.pop(ctx);
                _showToast(
                  _t('Album "$name" dibuat.', 'Album "$name" created.'),
                );
              },
              child: Text(_t('Simpan', 'Save')),
            ),
          ],
        );
      },
    );
  }

  /// Adds a chosen track from the user's library into a specific album.
  Future<void> _showAddTrackToAlbumDialog(AlbumPlaylist album) async {
    final available = _tracks
        .where((t) => !album.tracks.any((existing) => existing.id == t.id))
        .toList();

    if (available.isEmpty) {
      _showToast(
        _t(
          'Semua musik sudah ada di "${album.name}" atau Beranda masih kosong.',
          'All tracks are already in "${album.name}" or Home is empty.',
        ),
      );
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14141B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t('Tambah ke "${album.name}"', 'Add to "${album.name}"'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: available.length,
                    itemBuilder: (_, idx) {
                      final item = available[idx];
                      return ListTile(
                        leading: const Icon(Icons.music_note, color: Color(0xFFD9F99D)),
                        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(item.artist),
                        trailing: IconButton(
                          icon: const Icon(Icons.add_circle_outline, color: Color(0xFFD9F99D)),
                          onPressed: () {
                            setState(() {
                              album.tracks.add(item);
                            });
                            unawaited(_savePersistedData());
                            Navigator.pop(ctx);
                            _showToast(
                              _t(
                                '"${item.title}" ditambahkan ke "${album.name}".',
                                '"${item.title}" added to "${album.name}".',
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Opens album detail view where user can add or remove tracks inside that album.
  void _openAlbumDetail(AlbumPlaylist album) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111117),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            return DraggableScrollableSheet(
              initialChildSize: 0.72,
              minChildSize: 0.45,
              maxChildSize: 0.92,
              expand: false,
              builder: (_, scrollController) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              album.name,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await _showAddTrackToAlbumDialog(album);
                            },
                            icon: const Icon(Icons.add, size: 18),
                            label: Text(_t('Tambah Lagu', 'Add Track')),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _t(
                          '${album.tracks.length} musik dalam album',
                          '${album.tracks.length} track(s) in album',
                        ),
                        style: const TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: album.tracks.isEmpty
                            ? Center(
                                child: Text(
                                  _t(
                                    'Album ini masih kosong. Tekan "Tambah Lagu" di atas.',
                                    'This album is empty. Tap "Add Track" above.',
                                  ),
                                  style: const TextStyle(color: Colors.white54),
                                  textAlign: TextAlign.center,
                                ),
                              )
                            : ListView.builder(
                                controller: scrollController,
                                itemCount: album.tracks.length,
                                itemBuilder: (_, idx) {
                                  final track = album.tracks[idx];
                                  return ListTile(
                                    onTap: () {
                                      Navigator.pop(ctx);
                                      unawaited(_playTrack(track));
                                    },
                                    leading: const Icon(
                                      Icons.play_circle_fill,
                                      color: Color(0xFFD9F99D),
                                    ),
                                    title: Text(
                                      track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(track.artist),
                                    trailing: IconButton(
                                      tooltip: _t('Hapus dari album', 'Remove from album'),
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        color: Colors.redAccent,
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          album.tracks.removeAt(idx);
                                        });
                                        setSheetState(() {});
                                        unawaited(_savePersistedData());
                                        _showToast(
                                          _t(
                                            'Dihapus dari "${album.name}".',
                                            'Removed from "${album.name}".',
                                          ),
                                        );
                                      },
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  void _openNowPlayingSheet(TrackItem track) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF111118),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) {
        return StatefulBuilder(
          builder: (sheetCtx, setModalState) {
            final current = _activeTrack ?? track;
            final totalMs = math.max(1, _totalDuration.inMilliseconds);
            final val = (_position.inMilliseconds / totalMs).clamp(0.0, 1.0);

            return Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Container(
                    width: 170,
                    height: 170,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      gradient: LinearGradient(colors: current.gradient),
                    ),
                    child: const Icon(
                      Icons.music_note_rounded,
                      size: 72,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    current.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    current.artist,
                    style: const TextStyle(fontSize: 13, color: Colors.white60),
                  ),
                  const SizedBox(height: 16),
                  Slider(
                    value: val,
                    activeColor: const Color(0xFFD9F99D),
                    onChanged: (v) async {
                      final target = Duration(
                        milliseconds: (v * totalMs).round(),
                      );
                      await _player.seek(target);
                      setModalState(() => _position = target);
                    },
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _formatDuration(_position),
                        style: const TextStyle(fontSize: 11, color: Colors.white60),
                      ),
                      Text(
                        _formatDuration(_totalDuration),
                        style: const TextStyle(fontSize: 11, color: Colors.white60),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton(
                        onPressed: () async {
                          await _cycleSpeed();
                          setModalState(() {});
                        },
                        icon: Text(
                          '${_playbackSpeed}x',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFD9F99D),
                          ),
                        ),
                      ),
                      IconButton(
                        iconSize: 54,
                        onPressed: () async {
                          if (_isPlaying) {
                            await _player.pause();
                          } else if (_activeTrack == null) {
                            await _playTrack(current);
                          } else {
                            await _player.play();
                          }
                          setModalState(() {});
                        },
                        icon: Icon(
                          _isPlaying
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_filled,
                          color: const Color(0xFFD9F99D),
                        ),
                      ),
                      IconButton(
                        onPressed: () async {
                          await _playNextTrack();
                          setModalState(() {});
                        },
                        icon: const Icon(
                          Icons.skip_next_rounded,
                          size: 32,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// Opens support dialog containing TikTok, Instagram, and WhatsApp Channel links.
  void _showSupportDialog() {
    showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF16161F),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: Colors.white.withOpacity(0.12)),
          ),
          title: Text(
            _t('Dukungan & Kontak', 'Support & Channels'),
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _t(
                  'Ketuk salah satu akun atau saluran resmi di bawah untuk menyalin tautan/akun:',
                  'Tap any official account or channel below to copy the link/handle:',
                ),
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 12),
              _buildSupportTile(
                icon: Icons.music_video_rounded,
                label: 'TikTok',
                subtitle: '$_tiktokHandle • $_tiktokUrl',
                onTap: () {
                  Clipboard.setData(const ClipboardData(text: _tiktokUrl));
                  Navigator.pop(ctx);
                  _showToast(
                    _t(
                      'Tautan TikTok ($_tiktokHandle) disalin!',
                      'TikTok link ($_tiktokHandle) copied!',
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              _buildSupportTile(
                icon: Icons.camera_alt_rounded,
                label: 'Instagram',
                subtitle: '$_instagramHandle • $_instagramUrl',
                onTap: () {
                  Clipboard.setData(const ClipboardData(text: _instagramUrl));
                  Navigator.pop(ctx);
                  _showToast(
                    _t(
                      'Tautan Instagram ($_instagramHandle) disalin!',
                      'Instagram link ($_instagramHandle) copied!',
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              _buildSupportTile(
                icon: Icons.campaign_rounded,
                label: _t('Saluran WhatsApp', 'WhatsApp Channel'),
                subtitle: _whatsappChannelUrl,
                onTap: () {
                  Clipboard.setData(
                    const ClipboardData(text: _whatsappChannelUrl),
                  );
                  Navigator.pop(ctx);
                  _showToast(
                    _t(
                      'Tautan Saluran WhatsApp disalin!',
                      'WhatsApp Channel link copied!',
                    ),
                  );
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(_t('Tutup', 'Close')),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSupportTile({
    required IconData icon,
    required String label,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.05),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withOpacity(0.1)),
        ),
        child: Row(
          children: [
            Icon(icon, color: const Color(0xFFD9F99D), size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white60),
                  ),
                ],
              ),
            ),
            const Icon(Icons.copy_rounded, size: 16, color: Colors.white54),
          ],
        ),
      ),
    );
  }

  List<TrackItem> get _frequentlyPlayedTracks {
    final scored = _tracks.where((t) => (_playCountById[t.id] ?? 0) > 0).toList();
    scored.sort((a, b) {
      final countDiff =
          (_playCountById[b.id] ?? 0).compareTo(_playCountById[a.id] ?? 0);
      if (countDiff != 0) return countDiff;
      final aRecent = _recentTrackIds.indexOf(a.id);
      final bRecent = _recentTrackIds.indexOf(b.id);
      return (aRecent == -1 ? 999 : aRecent)
          .compareTo(bRecent == -1 ? 999 : bRecent);
    });
    return scored;
  }

  List<TrackItem> get _filteredTracks {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _tracks;
    return _tracks
        .where((t) =>
            t.title.toLowerCase().contains(q) ||
            t.artist.toLowerCase().contains(q) ||
            t.album.toLowerCase().contains(q))
        .toList();
  }

  Widget _buildHeaderBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          const Icon(Icons.graphic_eq, color: Color(0xFFD9F99D), size: 24),
          const SizedBox(width: 8),
          const Text(
            'Ifsic',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: -0.5,
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: _toggleLanguage,
            style: TextButton.styleFrom(
              backgroundColor: Colors.white.withOpacity(0.07),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              _isId ? 'ID / EN' : 'EN / ID',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: Color(0xFFD9F99D),
              ),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: _t('Sleep Timer', 'Sleep Timer'),
            onPressed: _showSleepTimerSheet,
            icon: Icon(
              Icons.bedtime_outlined,
              color: _sleepRemaining != null
                  ? const Color(0xFFD9F99D)
                  : Colors.white70,
            ),
          ),
          IconButton(
            tooltip: _t('Dukungan', 'Support'),
            onPressed: _showSupportDialog,
            icon: const Icon(Icons.support_agent_rounded, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _buildTrackRow(TrackItem track, int index) {
    final isCurrent = _activeTrack?.id == track.id;
    return ListTile(
      onTap: () => unawaited(_playTrack(track, index: index)),
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: LinearGradient(colors: track.gradient),
        ),
        child: Icon(
          isCurrent && _isPlaying ? Icons.graphic_eq : Icons.music_note_rounded,
          color: Colors.white,
          size: 20,
        ),
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: isCurrent ? const Color(0xFFD9F99D) : Colors.white,
        ),
      ),
      subtitle: Text(
        track.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: Colors.white60),
      ),
      trailing: PopupMenuButton<String>(
        icon: const Icon(Icons.more_vert, color: Colors.white54),
        onSelected: (value) async {
          if (value == 'delete') {
            setState(() {
              _tracks.removeWhere((t) => t.id == track.id);
              for (final p in _playlists) {
                p.tracks.removeWhere((t) => t.id == track.id);
              }
              if (_activeTrack?.id == track.id) {
                _activeTrack = _tracks.isNotEmpty ? _tracks.first : null;
                _isPlaying = false;
              }
            });
            await _savePersistedData();
            _showToast(
              _t('Musik dihapus.', 'Track removed.'),
            );
          } else if (value.startsWith('album:')) {
            final albumId = value.substring('album:'.length);
            final targetAlbum = _playlists.firstWhere((p) => p.id == albumId);
            if (!targetAlbum.tracks.any((t) => t.id == track.id)) {
              setState(() => targetAlbum.tracks.add(track));
              await _savePersistedData();
              _showToast(
                _t(
                  '"${track.title}" masuk ke "${targetAlbum.name}".',
                  '"${track.title}" added to "${targetAlbum.name}".',
                ),
              );
            }
          }
        },
        itemBuilder: (_) => [
          ..._playlists.map(
            (p) => PopupMenuItem<String>(
              value: 'album:${p.id}',
              child: Text(
                _t('Masukkan ke album "${p.name}"', 'Add to album "${p.name}"'),
              ),
            ),
          ),
          PopupMenuItem<String>(
            value: 'delete',
            child: Text(
              _t('Hapus musik', 'Delete track'),
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHomeTab() {
    return ListView(
      padding: const EdgeInsets.only(bottom: 110),
      children: [
        _buildHeaderBar(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t('Daftar Musik Kamu', 'Your Music List'),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      _t(
                        '${_tracks.length} lagu tersimpan di perangkat',
                        '${_tracks.length} saved track(s) on device',
                      ),
                      style: const TextStyle(fontSize: 12, color: Colors.white60),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: _pickAndImportAudio,
                icon: const Icon(Icons.library_add_rounded, size: 18),
                label: Text(_t('Impor Musik', 'Import Music')),
              ),
            ],
          ),
        ),
        if (_tracks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 56),
            child: Column(
              children: [
                const Icon(
                  Icons.queue_music_rounded,
                  size: 56,
                  color: Colors.white30,
                ),
                const SizedBox(height: 12),
                Text(
                  _t(
                    'Belum ada musik di Beranda. Tekan "Impor Musik" untuk menambahkan lagu kamu sendiri.',
                    'No music on Home yet. Tap "Import Music" to add your own tracks.',
                  ),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white54),
                ),
              ],
            ),
          )
        else
          ...List.generate(
            _tracks.length,
            (idx) => _buildTrackRow(_tracks[idx], idx),
          ),
      ],
    );
  }

  Widget _buildSearchTab() {
    final frequent = _frequentlyPlayedTracks;
    final matches = _filteredTracks;
    final hasQuery = _searchQuery.trim().isNotEmpty;

    return ListView(
      padding: const EdgeInsets.only(bottom: 110),
      children: [
        _buildHeaderBar(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          child: TextField(
            controller: _searchController,
            onChanged: (val) => setState(() => _searchQuery = val),
            decoration: InputDecoration(
              hintText: _t('Cari musik tersimpan...', 'Search saved music...'),
              prefixIcon: const Icon(Icons.search),
              suffixIcon: hasQuery
                  ? IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                    )
                  : null,
              filled: true,
              fillColor: Colors.white.withOpacity(0.06),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(18),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        if (hasQuery) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              _t('Hasil Pencarian', 'Search Results'),
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ),
          if (matches.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _t('Musik tidak ditemukan.', 'No matching tracks found.'),
                style: const TextStyle(color: Colors.white54),
              ),
            )
          else
            ...List.generate(
              matches.length,
              (idx) => _buildTrackRow(matches[idx], idx),
            ),
        ] else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _t(
                      'Riwayat Musik Sering Diputar',
                      'Frequently Played History',
                    ),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                if (frequent.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => unawaited(_clearPlayHistory()),
                    icon: const Icon(
                      Icons.delete_sweep_rounded,
                      size: 18,
                      color: Colors.redAccent,
                    ),
                    label: Text(
                      _t('Hapus Riwayat', 'Clear History'),
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.redAccent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (frequent.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Text(
                _t(
                  'Belum ada riwayat putar. Putar musikmu agar muncul di sini.',
                  'No play history yet. Play your tracks to see them here.',
                ),
                style: const TextStyle(color: Colors.white54),
              ),
            )
          else
            ...List.generate(
              frequent.length,
              (idx) => ListTile(
                onTap: () => unawaited(_playTrack(frequent[idx])),
                leading: const Icon(
                  Icons.history_rounded,
                  color: Color(0xFFD9F99D),
                ),
                title: Text(
                  frequent[idx].title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(frequent[idx].artist),
                trailing: Text(
                  '${_playCountById[frequent[idx].id] ?? 0}x',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFD9F99D),
                  ),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildAlbumsTab() {
    return ListView(
      padding: const EdgeInsets.only(bottom: 110),
      children: [
        _buildHeaderBar(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t('Album Kamu', 'Your Albums'),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      _t(
                        'Pisahkan musik ke album buatanmu sendiri',
                        'Organize tracks into your own named albums',
                      ),
                      style: const TextStyle(fontSize: 12, color: Colors.white60),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                onPressed: _showCreateAlbumDialog,
                icon: const Icon(Icons.create_new_folder_rounded, size: 18),
                label: Text(_t('Album Baru', 'New Album')),
              ),
            ],
          ),
        ),
        if (_playlists.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 52),
            child: Text(
              _t(
                'Belum ada album. Tekan "Album Baru" untuk memberi nama album dan mengelompokkan musik.',
                'No albums yet. Tap "New Album" to name an album and group your tracks.',
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54),
            ),
          )
        else
          ..._playlists.map((album) {
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: Colors.white.withOpacity(0.05),
              child: ListTile(
                onTap: () => _openAlbumDetail(album),
                leading: const Icon(
                  Icons.folder_special_rounded,
                  color: Color(0xFFD9F99D),
                  size: 28,
                ),
                title: Text(
                  album.name,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                subtitle: Text(
                  _t(
                    '${album.tracks.length} musik',
                    '${album.tracks.length} track(s)',
                  ),
                ),
                trailing: PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert),
                  onSelected: (choice) async {
                    if (choice == 'add') {
                      await _showAddTrackToAlbumDialog(album);
                    } else if (choice == 'delete_album') {
                      setState(() {
                        _playlists.removeWhere((p) => p.id == album.id);
                      });
                      await _savePersistedData();
                      _showToast(
                        _t(
                          'Album "${album.name}" dihapus.',
                          'Album "${album.name}" deleted.',
                        ),
                      );
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem<String>(
                      value: 'add',
                      child: Text(_t('Tambah musik', 'Add tracks')),
                    ),
                    PopupMenuItem<String>(
                      value: 'delete_album',
                      child: Text(
                        _t('Hapus album', 'Delete album'),
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }

  Widget _buildMiniPlayer(TrackItem track) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: const Color(0xFF1A1A24),
        borderRadius: BorderRadius.circular(18),
        elevation: 6,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => _openNowPlayingSheet(track),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    gradient: LinearGradient(colors: track.gradient),
                  ),
                  child: const Icon(Icons.music_note, color: Colors.white, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        '${track.artist} • ${_formatDuration(_position)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Colors.white60),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () async {
                    if (_isPlaying) {
                      await _player.pause();
                    } else if (_activeTrack == null) {
                      await _playTrack(track);
                    } else {
                      await _player.play();
                    }
                  },
                  icon: _isBuffering
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFFD9F99D),
                          ),
                        )
                      : Icon(
                          _isPlaying
                              ? Icons.pause_circle_filled
                              : Icons.play_circle_filled,
                          color: const Color(0xFFD9F99D),
                          size: 32,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sleepTimer?.cancel();
    for (final sub in _playerSubscriptions) {
      unawaited(sub.cancel());
    }
    _searchController.dispose();
    _ambientController.dispose();
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabs = [
      _buildHomeTab(),
      _buildSearchTab(),
      _buildAlbumsTab(),
    ];

    final currentTrack = _activeTrack ?? (_tracks.isNotEmpty ? _tracks.first : null);

    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                final slide = Tween<Offset>(
                  begin: const Offset(0.03, 0),
                  end: Offset.zero,
                ).animate(animation);
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: slide,
                    child: child,
                  ),
                );
              },
              child: KeyedSubtree(
                key: ValueKey<int>(_currentTabIndex),
                child: tabs[_currentTabIndex],
              ),
            ),
          ),
          if (_showSplash)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 420),
                  opacity: _splashOpacity,
                  child: Container(
                    color: const Color(0xFF0A0A0D),
                    alignment: Alignment.center,
                    child: AnimatedScale(
                      duration: const Duration(milliseconds: 550),
                      scale: _splashScale,
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.graphic_eq_rounded,
                            size: 56,
                            color: Color(0xFFD9F99D),
                          ),
                          SizedBox(height: 10),
                          Text(
                            'Ifsic',
                            style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (currentTrack != null) _buildMiniPlayer(currentTrack),
          NavigationBar(
            selectedIndex: _currentTabIndex,
            onDestinationSelected: (idx) => setState(() => _currentTabIndex = idx),
            destinations: [
              NavigationDestination(
                icon: const Icon(Icons.home_outlined),
                selectedIcon: const Icon(Icons.home),
                label: _t('Beranda', 'Home'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.search),
                selectedIcon: const Icon(Icons.search),
                label: _t('Cari', 'Search'),
              ),
              NavigationDestination(
                icon: const Icon(Icons.folder_outlined),
                selectedIcon: const Icon(Icons.folder),
                label: _t('Album', 'Albums'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}