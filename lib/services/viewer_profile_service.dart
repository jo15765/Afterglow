import 'package:flutter/material.dart';

import '../models/viewer_profile.dart';
import '../widgets/pin_pad.dart';
import 'playback_service.dart';
import 'playlist_manager.dart';
import 'storage_service.dart';
import 'home_wallpaper.dart';
import 'dart:typed_data';
import 'dart:io';
import '../models/profile_copy.dart';
import 'profile_photos.dart';
import 'parental_pin.dart';
import 'music/ytm_account.dart';
import '../utils/app_store.dart';

bool profileRelockDue(Duration away, int relockMinutes) =>
    relockMinutes <= 0 || away >= Duration(minutes: relockMinutes);

class ViewerProfileService extends ChangeNotifier {
  ViewerProfileService(
      this._storage, this._playlistManager, this._playbackService,
      {VoidCallback? onViewerChanged})
      : _onViewerChanged = onViewerChanged {
    _profiles = _storage.getViewerProfiles();
    _activeId = _storage.getActiveViewerId();

    if (!_profiles.any((p) => p.id == _activeId)) {
      _activeId = ViewerProfile.mainId;
    }
  }

  final VoidCallback? _onViewerChanged;
  final StorageService _storage;
  final PlaylistManager _playlistManager;
  final PlaybackService _playbackService;

  late List<ViewerProfile> _profiles;
  late String _activeId;

  List<ViewerProfile> get profiles => List.unmodifiable(_profiles);

  ViewerProfile get active => _profiles.firstWhere((p) => p.id == _activeId,
      orElse: ViewerProfile.main);

  bool get isActiveRestricted => active.isRestricted;

  bool _lockedOut = false;
  bool get lockedOut => _lockedOut;

  bool lockActive() {
    if (!active.isLocked || active.isRestricted) return false;
    _lockedOut = true;
    return true;
  }

  bool needsPinFor(ViewerProfile target) {
    if (target.id == _activeId) {
      return _lockedOut && target.isLocked;
    }
    return active.isRestricted || (target.isLocked && !target.isRestricted);
  }

  Future<bool> setLocked(BuildContext context, String id, bool locked) async {
    final pin = ParentalPin(_storage);

    final ok = pin.isSet
        ? await promptForPin(context)
        : (!locked || await setupPinFlow(context));
    if (!ok) return false;
    _profiles = _profiles
        .map((p) => p.id == id ? p.copyWith(isLocked: locked) : p)
        .toList();
    await _persist();
    notifyListeners();
    return true;
  }

  ProfilePhotos get photos => _storage.profilePhotos;
  Future<File> photoFile(String id) => photos.file(id);
  Future<void> setPhoto(String id, Uint8List bytes) async {
    final profile = _profiles.firstWhere((p) => p.id == id);
    final target = await photos.file(id);
    await FileImage(target).evict();
    await photos.save(id, bytes);
    await FileImage(target).evict();
    if (!_profiles.any((p) => p.id == id)) {
      await photos.remove(id);
      return;
    }
    _profiles = _profiles
        .map((p) =>
            p.id == id ? p.copyWith(photoVersion: profile.photoVersion + 1) : p)
        .toList();
    await _persist();
    notifyListeners();
  }

  Future<void> removePhoto(String id) async {
    await FileImage(await photos.file(id)).evict();
    await photos.remove(id);
    _profiles = _profiles
        .map((p) => p.id == id ? p.copyWith(photoVersion: 0) : p)
        .toList();
    await _persist();
    notifyListeners();
  }

  Future<void> setColour(String id, int index) async {
    _profiles = _profiles
        .map((p) => p.id == id ? p.copyWith(colorIndex: index) : p)
        .toList();
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() => _storage.setViewerProfiles(_profiles);

  Future<ViewerProfile> createProfile(
      {required String name,
      required int colorIndex,
      required bool isRestricted,
      Set<ProfileCopy> copyFromMain = const {},
      Uint8List? photo}) async {
    final profile = ViewerProfile(
      id: 'vp${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      colorIndex: colorIndex,
      isRestricted: isRestricted,
      createdAt: DateTime.now(),
    );
    await _storage.copyMainToViewer(profile.id, copyFromMain,
        restricted: isRestricted);
    if (photo != null) await photos.save(profile.id, photo);
    final created = profile.copyWith(photoVersion: photo == null ? 0 : 1);
    _profiles = [..._profiles, created];
    await _persist();
    notifyListeners();
    return created;
  }

  Future<void> renameProfile(String id, String name) async {
    _profiles =
        _profiles.map((p) => p.id == id ? p.copyWith(name: name) : p).toList();
    await _persist();
    notifyListeners();
  }

  Future<bool> deleteProfile(String id) async {
    if (id == ViewerProfile.mainId || id == _activeId) return false;
    _profiles = _profiles.where((p) => p.id != id).toList();
    await _persist();
    await _storage.deleteViewerData(id);

    if (!kAppStoreBinary) await YtmAccounts.instance.forgetViewer(id);
    await _storage.deleteCacheFile('recently_played_vp_$id');
    await photos.remove(id);
    try {
      await HomeWallpaper.instance.remove(id);
    } catch (_) {}
    notifyListeners();
    return true;
  }

  Future<bool> switchTo(BuildContext context, String targetId,
      {bool unlocked = false}) async {
    final target = _profiles.where((p) => p.id == targetId).firstOrNull;
    if (target == null) return false;
    if (targetId == _activeId && !_lockedOut) return true;

    if (needsPinFor(target) && !unlocked) {
      final unlocked = await promptForPin(context);
      if (!unlocked) return false;
    }
    if (targetId == _activeId) {

      _lockedOut = false;
      notifyListeners();
      return true;
    }
    _lockedOut = false;
    await _playbackService.stop();
    _activeId = targetId;
    await _storage.setActiveViewerId(targetId);
    _playlistManager.applyActiveViewer();
    await _playbackService.reloadForViewer();
    _onViewerChanged?.call();
    notifyListeners();
    return true;
  }

  Future<bool> requireUnlock(BuildContext context) async {
    if (!isActiveRestricted) return true;
    return promptForPin(context);
  }
}
