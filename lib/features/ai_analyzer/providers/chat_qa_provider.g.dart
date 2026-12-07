// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'chat_qa_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Everything the chat reads, loaded. The app shows one tab at a time, so on
/// the Ask tab nothing else may be keeping accounts, budgets or goals loaded;
/// reading them then would find nothing. The chat waits for this before it
/// classifies or answers, and the Ask tab listens to it to keep it all warm.

@ProviderFor(chatDataLoaded)
final chatDataLoadedProvider = ChatDataLoadedProvider._();

/// Everything the chat reads, loaded. The app shows one tab at a time, so on
/// the Ask tab nothing else may be keeping accounts, budgets or goals loaded;
/// reading them then would find nothing. The chat waits for this before it
/// classifies or answers, and the Ask tab listens to it to keep it all warm.

final class ChatDataLoadedProvider
    extends $FunctionalProvider<AsyncValue<void>, void, FutureOr<void>>
    with $FutureModifier<void>, $FutureProvider<void> {
  /// Everything the chat reads, loaded. The app shows one tab at a time, so on
  /// the Ask tab nothing else may be keeping accounts, budgets or goals loaded;
  /// reading them then would find nothing. The chat waits for this before it
  /// classifies or answers, and the Ask tab listens to it to keep it all warm.
  ChatDataLoadedProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatDataLoadedProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$chatDataLoadedHash();

  @$internal
  @override
  $FutureProviderElement<void> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<void> create(Ref ref) {
    return chatDataLoaded(ref);
  }
}

String _$chatDataLoadedHash() => r'ae7f5ec72d1d719c06005c53358c5328ed86c315';

@ProviderFor(chatContext)
final chatContextProvider = ChatContextProvider._();

final class ChatContextProvider
    extends
        $FunctionalProvider<
          Map<String, dynamic>,
          Map<String, dynamic>,
          Map<String, dynamic>
        >
    with $Provider<Map<String, dynamic>> {
  ChatContextProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatContextProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$chatContextHash();

  @$internal
  @override
  $ProviderElement<Map<String, dynamic>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Map<String, dynamic> create(Ref ref) {
    return chatContext(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<String, dynamic> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<String, dynamic>>(value),
    );
  }
}

String _$chatContextHash() => r'86f61f58c55b43b545e07d2f11d2123645fcfe80';

@ProviderFor(ChatQa)
final chatQaProvider = ChatQaProvider._();

final class ChatQaProvider extends $NotifierProvider<ChatQa, ChatQaState> {
  ChatQaProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'chatQaProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$chatQaHash();

  @$internal
  @override
  ChatQa create() => ChatQa();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ChatQaState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ChatQaState>(value),
    );
  }
}

String _$chatQaHash() => r'f000cfe47341ce408c05c30aed017ce831f3e8ad';

abstract class _$ChatQa extends $Notifier<ChatQaState> {
  ChatQaState build();
  @$mustCallSuper
  @override
  void runBuild() {
    final ref = this.ref as $Ref<ChatQaState, ChatQaState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<ChatQaState, ChatQaState>,
              ChatQaState,
              Object?,
              Object?
            >;
    element.handleCreate(ref, build);
  }
}
