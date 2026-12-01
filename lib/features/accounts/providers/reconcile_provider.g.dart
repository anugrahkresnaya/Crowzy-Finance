// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'reconcile_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(reconcileActions)
final reconcileActionsProvider = ReconcileActionsProvider._();

final class ReconcileActionsProvider
    extends
        $FunctionalProvider<
          ReconcileActions,
          ReconcileActions,
          ReconcileActions
        >
    with $Provider<ReconcileActions> {
  ReconcileActionsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'reconcileActionsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$reconcileActionsHash();

  @$internal
  @override
  $ProviderElement<ReconcileActions> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ReconcileActions create(Ref ref) {
    return reconcileActions(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ReconcileActions value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ReconcileActions>(value),
    );
  }
}

String _$reconcileActionsHash() => r'7f478fb24ae5a1986bc48e30d65b06580a572ea6';
