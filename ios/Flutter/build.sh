#!/bin/sh
set -e

case "${FLUTTER_BUILD_MODE:-$CONFIGURATION}" in
  *[Rr]elease*|*[Pp]rofile*)
    DART_DEFINES="$("$FLUTTER_ROOT/bin/dart" "$SRCROOT/../tool/api_defines.dart")"
    export DART_DEFINES
    ;;
esac

exec /bin/sh "$FLUTTER_ROOT/packages/flutter_tools/bin/xcode_backend.sh" build
