import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import '../core/models/playback_state.dart';
import 'spectrum_mapper.dart';

/// Metadata for a selectable OS playback output device.
class AudioOutputDevice {
  const AudioOutputDevice({
    required this.id,
    required this.name,
    required this.isDefault,
  });

  final int id;
  final String name;
  final bool isDefault;
}

/// Real-time audio analysis frame fed to 60fps local visualizers and `/ws/stage`.
class AudioFrame {
  const AudioFrame({
    required this.fft,
    required this.wave,
    required this.bands24,
    required this.bassEnergy,
    required this.midEnergy,
    required this.highEnergy,
    required this.beatPulse,
  });

  factory AudioFrame.empty() => AudioFrame(
        fft: Float32List(256),
        wave: Float32List(256),
        bands24: List<int>.filled(24, 0),
        bassEnergy: 0,
        midEnergy: 0,
        highEnergy: 0,
        beatPulse: 0,
      );

  final Float32List fft;
  final Float32List wave;
  final List<int> bands24;
  final double bassEnergy;
  final double midEnergy;
  final double highEnergy;
  final double beatPulse;
}

class _DeckHandle {
  AudioSource? source;
  SoundHandle? handle;
  double logicalVolume = 1.0;
}

/// Dual-deck `flutter_soloud` engine supporting independent Deck A / B voices and real-time FFT.
class SoLoudAudioEngine {
  final SoLoud _soloud = SoLoud.instance;
  final Map<DeckSlot, _DeckHandle> _decks = {
    DeckSlot.deckA: _DeckHandle(),
    DeckSlot.deckB: _DeckHandle(),
  };
  final Map<String, AudioSource> _sfxSources = {};

  final ValueNotifier<AudioFrame> frameNotifier =
      ValueNotifier<AudioFrame>(AudioFrame.empty());

  StreamSubscription<AudioVisualizationData>? _visSub;
  double _rollingBass = 0.0;
  double _beatDecay = 0.0;
  bool _initialized = false;
  bool _loudnessEnhancerEnabled = false;
  double _masterVolume = 0.85;
  double _musicGainMultiplier = 1.0;

  bool get isInitialized => _initialized;
  bool get loudnessEnhancerEnabled => _loudnessEnhancerEnabled;

  @visibleForTesting
  double get masterVolume => _masterVolume;

  @visibleForTesting
  double get musicGainMultiplier => _musicGainMultiplier;

  Future<void> init() async {
    if (_initialized) return;
    await _soloud.init();
    _configureVisualization(true);
    _visSub = _soloud.audioVisualizationEvents.listen(_onVisualizationData);
    _initialized = true;
    if (_loudnessEnhancerEnabled) {
      await _applyLoudnessEnhancer();
    }
  }

  /// Enables or disables global musical compression + safety limiting to level track loudness.
  Future<void> setLoudnessEnhancerEnabled(bool enabled) async {
    _loudnessEnhancerEnabled = enabled;
    if (!_initialized) return;
    await _applyLoudnessEnhancer();
  }

  Future<void> _applyLoudnessEnhancer() async {
    try {
      final compressor = _soloud.filters.compressorFilter;
      final limiter = _soloud.filters.limiterFilter;
      if (_loudnessEnhancerEnabled) {
        if (!compressor.isActive) {
          compressor.activate(
            index: 0,
            fade: const Duration(milliseconds: 25),
          );
        }
        compressor.wet.value = 1.0;
        compressor.threshold.value = -22.0;
        compressor.ratio.value = 4.5;
        compressor.kneeWidth.value = 10.0;
        compressor.attackTime.value = 15.0;
        compressor.releaseTime.value = 260.0;
        compressor.makeupGain.value = 10.0;

        if (!limiter.isActive) {
          limiter.activate(
            fade: const Duration(milliseconds: 25),
          );
        }
        limiter.wet.value = 1.0;
        limiter.threshold.value = 0.0;
        limiter.outputCeiling.value = -1.0;
        limiter.kneeWidth.value = 4.0;
        limiter.attackTime.value = 3.0;
        limiter.releaseTime.value = 80.0;
      } else {
        if (limiter.isActive) {
          await limiter.deactivate(fade: const Duration(milliseconds: 25));
        }
        if (compressor.isActive) {
          await compressor.deactivate(fade: const Duration(milliseconds: 25));
        }
      }
    } catch (_) {
      // Ignore filter errors during teardown or audio-device transitions.
    }
  }

  void _configureVisualization(bool enabled) {
    // 512-sample window gives ~11.6 ms cadence for tight beat lock.
    // Zero C++ attack lag lets transients pop on the exact beat frame.
    _soloud.setFftDecibelRange(-78.0, -24.0);
    _soloud.setFftSmoothing(0.55, attack: 0.0);
    _soloud.setVisualizationEnabled(
      enabled,
      windowSize: 512,
      kind: VisualizationKind.waveAndFft,
    );
  }

  void _onVisualizationData(AudioVisualizationData data) {
    final rawFft = data.fftData ?? Float32List(0);
    final rawWave = data.waveData ?? Float32List(0);
    if (rawFft.isEmpty && rawWave.isEmpty) return;

    final fft = Float32List(256);
    final fftLen = math.min(256, rawFft.length);
    for (var i = 0; i < fftLen; i++) {
      fft[i] = rawFft[i].clamp(0.0, 1.0);
    }

    final wave = Float32List(256);
    final waveLen = math.min(256, rawWave.length);
    for (var i = 0; i < waveLen; i++) {
      wave[i] = rawWave[i].clamp(-1.0, 1.0);
    }

    final bands24 = _downsample24(fft);
    final bass = _avgRange(fft, 1, 10);
    final mid = _avgRange(fft, 10, 64);
    final high = _avgRange(fft, 64, 180);

    _rollingBass = _rollingBass * 0.90 + bass * 0.10;
    if (bass > _rollingBass * 1.28 && bass > 0.12) {
      _beatDecay = math.min(1.0, (bass - _rollingBass) * 3.5);
    } else {
      _beatDecay *= 0.86;
    }

    frameNotifier.value = AudioFrame(
      fft: fft,
      wave: wave,
      bands24: bands24,
      bassEnergy: bass,
      midEnergy: mid,
      highEnergy: high,
      beatPulse: _beatDecay.clamp(0.0, 1.0),
    );
  }

  static double _avgRange(Float32List data, int start, int end) {
    if (data.isEmpty || end <= start) return 0.0;
    var sum = 0.0;
    final hi = math.min(end, data.length);
    for (var i = start; i < hi; i++) {
      sum += data[i];
    }
    return (sum / math.max(1, hi - start)).clamp(0.0, 1.0);
  }

  static List<int> _downsample24(Float32List fft) {
    final mapped = SpectrumMapper.mapLogSpectrum(fft, 24);
    return mapped
        .map((v) => (v * 255).round().clamp(0, 255))
        .toList(growable: false);
  }

  void setVisualizationActive(bool enabled) {
    if (!_initialized) return;
    try {
      _configureVisualization(enabled);
    } catch (_) {
      // Ignore visualization toggle errors during teardown or device transitions.
    }
  }

  /// Loads [filePath] into [slot] and returns its detected duration in ms.
  Future<int> loadDeck(DeckSlot slot, String filePath) async {
    await stopAndClearDeck(slot);
    final source = await _soloud.loadFile(filePath, mode: LoadMode.disk);
    _decks[slot]!.source = source;
    return _soloud.getLength(source).inMilliseconds;
  }

  /// Starts playback on [slot] with normalized [volume] and optional [startAtMs].
  Future<void> playDeck(
    DeckSlot slot, {
    double volume = 1.0,
    int startAtMs = 0,
  }) async {
    final deck = _decks[slot]!;
    final source = deck.source;
    if (source == null) return;

    final clampedVol = volume.clamp(0.0, 1.5);
    deck.logicalVolume = clampedVol;
    final handle = _soloud.play(
      source,
      volume: (clampedVol * _musicGainMultiplier).clamp(0.0, 1.5),
    );
    deck.handle = handle;
    if (startAtMs > 0) {
      await _soloud.seek(handle, Duration(milliseconds: startAtMs));
    }
  }

  void setDeckVolume(DeckSlot slot, double volume) {
    final deck = _decks[slot];
    if (deck == null) return;
    deck.logicalVolume = volume.clamp(0.0, 1.5);
    final handle = deck.handle;
    if (handle == null) return;
    if (_soloud.getIsValidVoiceHandle(handle)) {
      _soloud.setVolume(
        handle,
        (deck.logicalVolume * _musicGainMultiplier).clamp(0.0, 1.5),
      );
    }
  }

  void setMasterVolume(double volume) {
    _masterVolume = volume.clamp(0.0, 1.0);
    if (!_initialized) return;
    _soloud.setGlobalVolume(_masterVolume);
  }

  /// Scales only the music decks (Deck A & Deck B), leaving one-shot SFX/jingles un-ducked.
  void setMusicGainMultiplier(double multiplier) {
    _musicGainMultiplier = multiplier.clamp(0.0, 1.0);
    if (!_initialized) return;
    for (final deck in _decks.values) {
      final handle = deck.handle;
      if (handle != null && _soloud.getIsValidVoiceHandle(handle)) {
        _soloud.setVolume(
          handle,
          (deck.logicalVolume * _musicGainMultiplier).clamp(0.0, 1.5),
        );
      }
    }
  }

  /// Lists available OS playback output devices (safe before init or in tests).
  List<AudioOutputDevice> listPlaybackDevices() {
    try {
      final devices = _soloud.listPlaybackDevices();
      return devices
          .map(
            (d) => AudioOutputDevice(
              id: d.id,
              name: d.name,
              isDefault: d.isDefault,
            ),
          )
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  /// Switches output device live while keeping loaded voices/decks intact.
  /// Pass null for both arguments to switch back to the system default device.
  Future<bool> switchPlaybackDevice({int? deviceId, String? deviceName}) async {
    if (!_initialized) return false;
    try {
      PlaybackDevice? target;
      final wantName = deviceName?.trim().toLowerCase() ?? '';
      if (deviceId != null || wantName.isNotEmpty) {
        final available = _soloud.listPlaybackDevices();
        for (final d in available) {
          if (deviceId != null && d.id == deviceId) {
            target = d;
            break;
          }
          if (wantName.isNotEmpty && d.name.trim().toLowerCase() == wantName) {
            target = d;
            break;
          }
        }
        if (target == null) {
          return false;
        }
      }
      await _soloud.changeDevice(newDevice: target);
      _configureVisualization(true);
      if (_loudnessEnhancerEnabled) {
        await _applyLoudnessEnhancer();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Re-opens the preferred playback device, falling back to system default.
  Future<bool> reconnectAudioDevice({String? preferredDeviceName}) async {
    final trimmed = preferredDeviceName?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      final ok = await switchPlaybackDevice(deviceName: trimmed);
      if (ok) return true;
    }
    return switchPlaybackDevice();
  }

  void setPaused(DeckSlot slot, bool paused) {
    final handle = _decks[slot]?.handle;
    if (handle != null && _soloud.getIsValidVoiceHandle(handle)) {
      _soloud.setPause(handle, paused);
    }
    if (paused) {
      frameNotifier.value = AudioFrame.empty();
    }
  }

  bool isDeckPlaying(DeckSlot slot) {
    final handle = _decks[slot]?.handle;
    if (handle == null) return false;
    if (!_soloud.getIsValidVoiceHandle(handle)) return false;
    return !_soloud.getPause(handle);
  }

  bool isHandleValid(DeckSlot slot) {
    final handle = _decks[slot]?.handle;
    if (handle == null) return false;
    return _soloud.getIsValidVoiceHandle(handle);
  }

  int getDeckPositionMs(DeckSlot slot) {
    final handle = _decks[slot]?.handle;
    if (handle == null || !_soloud.getIsValidVoiceHandle(handle)) return 0;
    return _soloud.getPosition(handle).inMilliseconds;
  }

  Future<void> seekDeck(DeckSlot slot, int positionMs) async {
    final handle = _decks[slot]?.handle;
    if (handle == null || !_soloud.getIsValidVoiceHandle(handle)) return;
    await _soloud.seek(handle, Duration(milliseconds: math.max(0, positionMs)));
  }

  Future<void> stopAndClearDeck(DeckSlot slot) async {
    final deck = _decks[slot]!;
    final handle = deck.handle;
    if (handle != null && _soloud.getIsValidVoiceHandle(handle)) {
      await _soloud.stop(handle);
    }
    deck.handle = null;

    final source = deck.source;
    if (source != null) {
      await _soloud.disposeSource(source);
    }
    deck.source = null;
  }

  /// Plays a short one-shot soundboard WAV/MP3 without interrupting Deck A or Deck B.
  /// Bypasses [_musicGainMultiplier] so jingles stay loud while music decks are ducked.
  Future<bool> playOneShotFile(String filePath, {double volume = 1.0}) async {
    if (!_initialized) return false;
    try {
      var source = _sfxSources[filePath];
      if (source == null) {
        source = await _soloud.loadFile(filePath, mode: LoadMode.memory);
        _sfxSources[filePath] = source;
      }
      _soloud.play(source, volume: volume.clamp(0.0, 2.0));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> dispose() async {
    await _visSub?.cancel();
    await stopAndClearDeck(DeckSlot.deckA);
    await stopAndClearDeck(DeckSlot.deckB);
    for (final s in _sfxSources.values) {
      try {
        await _soloud.disposeSource(s);
      } catch (_) {}
    }
    _sfxSources.clear();
    frameNotifier.dispose();
    if (_initialized) {
      await _soloud.deinitAsync();
      _initialized = false;
    }
  }
}
