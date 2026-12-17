#!/usr/bin/env bash
# Builds a brand new Flutter app that depends on this plugin. A fresh app gets
# the defaults library users get (Swift Package Manager, current AGP), which the
# checked-in example app and unit tests do not exercise.
#
# Usage: build_fresh_app.sh ios true|false   (use Swift Package Manager or not)
#        build_fresh_app.sh android [false] [builtin-kotlin]
#        (builtin-kotlin turns on AGP 9 built-in Kotlin in the app)
set -euo pipefail

target="$1"
swiftpm="${2:-false}"
kotlin_mode="${3:-default}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
app_dir="$(mktemp -d)/ci_probe"

flutter create --platforms="$target" --project-name ci_probe "$app_dir"
cd "$app_dir"
flutter pub add flutter_assistant_intents --path "$repo_root"
perl -0pi -e "s/^flutter:\n/flutter:\n  config:\n    enable-swift-package-manager: $swiftpm\n/m" pubspec.yaml

# The plugin requires iOS 16, above the template's default.
if [ "$target" = "ios" ]; then
  perl -pi -e 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]+;/IPHONEOS_DEPLOYMENT_TARGET = 16.0;/' ios/Runner.xcodeproj/project.pbxproj
fi

if [ "$target" = "ios" ]; then
  flutter build ios --simulator --debug
else
  if [ "$kotlin_mode" = "builtin-kotlin" ]; then
    perl -pi -e 's/^android\.builtInKotlin=.*$/android.builtInKotlin=true/' android/gradle.properties
    grep -qx 'android.builtInKotlin=true' android/gradle.properties || echo 'android.builtInKotlin=true' >> android/gradle.properties
  fi
  log_file="$(mktemp)"
  flutter build apk --debug 2>&1 | tee "$log_file"
  # Flutter 3.44+ warns about plugins that apply the Kotlin Gradle Plugin.
  if grep -q 'apply Kotlin Gradle Plugin (KGP):.*flutter_assistant_intents' "$log_file"; then
    echo "flutter_assistant_intents is reported as applying the Kotlin Gradle Plugin" >&2
    exit 1
  fi
fi
