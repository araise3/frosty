// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'vod_player_store.dart';

// **************************************************************************
// StoreGenerator
// **************************************************************************

// ignore_for_file: non_constant_identifier_names, unnecessary_brace_in_string_interps, unnecessary_lambdas, prefer_expression_function_bodies, lines_longer_than_80_chars, avoid_as, avoid_annotating_with_dynamic, no_leading_underscores_for_local_identifiers

mixin _$VodPlayerStore on VodPlayerStoreBase, Store {
  late final _$_controllerAtom = Atom(
    name: 'VodPlayerStoreBase._controller',
    context: context,
  );

  NativeVideoPlayerController? get controller {
    _$_controllerAtom.reportRead();
    return super._controller;
  }

  @override
  NativeVideoPlayerController? get _controller => controller;

  @override
  set _controller(NativeVideoPlayerController? value) {
    _$_controllerAtom.reportWrite(value, super._controller, () {
      super._controller = value;
    });
  }

  late final _$_loadingAtom = Atom(
    name: 'VodPlayerStoreBase._loading',
    context: context,
  );

  bool get loading {
    _$_loadingAtom.reportRead();
    return super._loading;
  }

  @override
  bool get _loading => loading;

  @override
  set _loading(bool value) {
    _$_loadingAtom.reportWrite(value, super._loading, () {
      super._loading = value;
    });
  }

  late final _$_errorAtom = Atom(
    name: 'VodPlayerStoreBase._error',
    context: context,
  );

  String? get error {
    _$_errorAtom.reportRead();
    return super._error;
  }

  @override
  String? get _error => error;

  @override
  set _error(String? value) {
    _$_errorAtom.reportWrite(value, super._error, () {
      super._error = value;
    });
  }

  late final _$_availableQualitiesAtom = Atom(
    name: 'VodPlayerStoreBase._availableQualities',
    context: context,
  );

  List<String> get availableQualities {
    _$_availableQualitiesAtom.reportRead();
    return super._availableQualities;
  }

  @override
  List<String> get _availableQualities => availableQualities;

  @override
  set _availableQualities(List<String> value) {
    _$_availableQualitiesAtom.reportWrite(value, super._availableQualities, () {
      super._availableQualities = value;
    });
  }

  late final _$_restrictedQualitiesAtom = Atom(
    name: 'VodPlayerStoreBase._restrictedQualities',
    context: context,
  );

  List<String> get restrictedQualities {
    _$_restrictedQualitiesAtom.reportRead();
    return super._restrictedQualities;
  }

  @override
  List<String> get _restrictedQualities => restrictedQualities;

  @override
  set _restrictedQualities(List<String> value) {
    _$_restrictedQualitiesAtom.reportWrite(
      value,
      super._restrictedQualities,
      () {
        super._restrictedQualities = value;
      },
    );
  }

  late final _$_qualityAtom = Atom(
    name: 'VodPlayerStoreBase._quality',
    context: context,
  );

  String get quality {
    _$_qualityAtom.reportRead();
    return super._quality;
  }

  @override
  String get _quality => quality;

  @override
  set _quality(String value) {
    _$_qualityAtom.reportWrite(value, super._quality, () {
      super._quality = value;
    });
  }

  late final _$loadAsyncAction = AsyncAction(
    'VodPlayerStoreBase.load',
    context: context,
  );

  @override
  Future<void> load() {
    return _$loadAsyncAction.run(() => super.load());
  }

  late final _$setQualityAsyncAction = AsyncAction(
    'VodPlayerStoreBase.setQuality',
    context: context,
  );

  @override
  Future<void> setQuality(String quality) {
    return _$setQualityAsyncAction.run(() => super.setQuality(quality));
  }

  @override
  String toString() {
    return '''

    ''';
  }
}
