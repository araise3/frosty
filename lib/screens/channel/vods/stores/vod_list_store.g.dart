// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'vod_list_store.dart';

// **************************************************************************
// StoreGenerator
// **************************************************************************

// ignore_for_file: non_constant_identifier_names, unnecessary_brace_in_string_interps, unnecessary_lambdas, prefer_expression_function_bodies, lines_longer_than_80_chars, avoid_as, avoid_annotating_with_dynamic, no_leading_underscores_for_local_identifiers

mixin _$VodListStore on VodListStoreBase, Store {
  Computed<bool>? _$hasMoreComputed;

  @override
  bool get hasMore => (_$hasMoreComputed ??= Computed<bool>(
    () => super.hasMore,
    name: 'VodListStoreBase.hasMore',
  )).value;

  late final _$_typeAtom = Atom(
    name: 'VodListStoreBase._type',
    context: context,
  );

  VideoType get type {
    _$_typeAtom.reportRead();
    return super._type;
  }

  @override
  VideoType get _type => type;

  @override
  set _type(VideoType value) {
    _$_typeAtom.reportWrite(value, super._type, () {
      super._type = value;
    });
  }

  late final _$_videosAtom = Atom(
    name: 'VodListStoreBase._videos',
    context: context,
  );

  ObservableList<VideoTwitch> get videos {
    _$_videosAtom.reportRead();
    return super._videos;
  }

  @override
  ObservableList<VideoTwitch> get _videos => videos;

  @override
  set _videos(ObservableList<VideoTwitch> value) {
    _$_videosAtom.reportWrite(value, super._videos, () {
      super._videos = value;
    });
  }

  late final _$_isLoadingAtom = Atom(
    name: 'VodListStoreBase._isLoading',
    context: context,
  );

  bool get isLoading {
    _$_isLoadingAtom.reportRead();
    return super._isLoading;
  }

  @override
  bool get _isLoading => isLoading;

  @override
  set _isLoading(bool value) {
    _$_isLoadingAtom.reportWrite(value, super._isLoading, () {
      super._isLoading = value;
    });
  }

  late final _$_hasLoadedAtom = Atom(
    name: 'VodListStoreBase._hasLoaded',
    context: context,
  );

  bool get hasLoaded {
    _$_hasLoadedAtom.reportRead();
    return super._hasLoaded;
  }

  @override
  bool get _hasLoaded => hasLoaded;

  @override
  set _hasLoaded(bool value) {
    _$_hasLoadedAtom.reportWrite(value, super._hasLoaded, () {
      super._hasLoaded = value;
    });
  }

  late final _$_errorAtom = Atom(
    name: 'VodListStoreBase._error',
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

  late final _$setTypeAsyncAction = AsyncAction(
    'VodListStoreBase.setType',
    context: context,
  );

  @override
  Future<void> setType(VideoType type) {
    return _$setTypeAsyncAction.run(() => super.setType(type));
  }

  late final _$refreshAsyncAction = AsyncAction(
    'VodListStoreBase.refresh',
    context: context,
  );

  @override
  Future<void> refresh() {
    return _$refreshAsyncAction.run(() => super.refresh());
  }

  late final _$loadMoreAsyncAction = AsyncAction(
    'VodListStoreBase.loadMore',
    context: context,
  );

  @override
  Future<void> loadMore() {
    return _$loadMoreAsyncAction.run(() => super.loadMore());
  }

  late final _$_fetchAsyncAction = AsyncAction(
    'VodListStoreBase._fetch',
    context: context,
  );

  @override
  Future<void> _fetch(int generation) {
    return _$_fetchAsyncAction.run(() => super._fetch(generation));
  }

  @override
  String toString() {
    return '''
hasMore: ${hasMore}
    ''';
  }
}
