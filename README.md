# mac_usb_printer

Raw USB printing on **macOS** without CUPS.

Recent macOS versions no longer support "raw" CUPS queues, so label and
receipt printers that expect raw ZPL, EPL, TSPL, PPLA or ESC/POS commands can't
be fed through the system print system. This package talks to the printer's
USB printer-class interface directly through IOKit, using `dart:ffi` and a
small C library compiled automatically as a
[native asset](https://dart.dev/tools/hooks).

## Features

- List connected USB printers (manufacturer, product, serial, vid/pid).
- Send raw bytes to a printer, optionally reading a status reply.
- Stable address format to store in settings: `USB:VVVV:PPPP[:SERIAL]`.
- No CUPS, no drivers, no third-party native dependencies.

On other platforms the API is a no-op: `listPrinters()` returns an empty list
and `transfer()` returns an `isUnsupported` result.

## Setup

Requires a Dart/Flutter SDK with native assets (hooks) support and Xcode
command line tools on the build machine.

Sandboxed apps (Mac App Store) must add the USB entitlement to
`macos/Runner/DebugProfile.entitlements` and `macos/Runner/Release.entitlements`:

```xml
<key>com.apple.security.device.usb</key>
<true/>
```

## Usage

```dart
import 'dart:convert';

import 'package:mac_usb_printer/mac_usb_printer.dart';

void main() {
  final printers = MacUsbPrinter.listPrinters();
  for (final p in printers) {
    print('${p.displayName} -> ${p.address}');
  }

  // Store p.address.toString() and parse it back later.
  final address = UsbPrinterAddress.tryParse('USB:0A5F:0080')!;
  final result = MacUsbPrinter.transfer(
    address,
    utf8.encode('^XA^FO50,50^A0N,40,40^FDHello^FS^XZ'),
  );
  if (!result.isSuccess) print(result.message);
}
```

Reading a status reply (e.g. ZPL `~HS`):

```dart
final status = MacUsbPrinter.transfer(
  address,
  ascii.encode('~HS'),
  readLength: 128,
  timeout: const Duration(seconds: 2),
);
print(status.response);
```

`package:mac_usb_printer/usb_printer_address.dart` exposes only the address
parser and has no `dart:ffi` import, so it is safe to use in web builds.

## Notes

- Calls are synchronous; each write/read step is bounded by `timeout`.
  Run them in an isolate if you send large jobs from the UI thread.
- If another process holds the interface, `transfer()` returns `isBusy`.
