/// Native support library for package:media_kit's wakeup path; no Dart API.
///
/// Bundles `libmedia_kit_wakeup_port` (`media_kit_wakeup_port.framework` on
/// iOS), the C shim that media_kit passes to `mpv_set_wakeup_callback` where
/// this package is present. See `src/media_kit_wakeup_port.c`.
library;
