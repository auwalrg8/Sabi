import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'onboarding_provider.g.dart';

enum OnboardingPath { createNew, importNostr }

@riverpod
class OnboardingNotifier extends _$OnboardingNotifier {
  @override
  OnboardingState build() => OnboardingState();

  void setPath(OnboardingPath path) => state = state.copyWith(path: path);
  void setBackupMethod(BackupMethod method) =>
      state = state.copyWith(backupMethod: method);

  void clear() => state = OnboardingState();
}

enum BackupMethod { seedPhrase, skip }

class OnboardingState {
  final OnboardingPath? path;
  final BackupMethod? backupMethod;

  OnboardingState({this.path, this.backupMethod});

  OnboardingState copyWith({OnboardingPath? path, BackupMethod? backupMethod}) {
    return OnboardingState(
      path: path ?? this.path,
      backupMethod: backupMethod ?? this.backupMethod,
    );
  }
}
