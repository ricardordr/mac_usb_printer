// Copyright (c) 2026, RDR Solutions. All rights reserved.
// Use of this source code is governed by a MIT-style license that can be
// found in the LICENSE file.

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

/// Builds `src/mac_usb_printer.c` into a dylib for macOS only.
/// On other platforms no asset is produced and the Dart API reports
/// "unsupported" without touching FFI.
void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    if (input.config.code.targetOS != OS.macOS) return;

    final builder = CBuilder.library(
      name: 'mac_usb_printer',
      assetName: 'src/bindings.dart',
      sources: ['src/mac_usb_printer.c'],
      frameworks: ['IOKit', 'CoreFoundation'],
      flags: ['-Wno-deprecated-declarations'],
    );
    await builder.run(input: input, output: output);
  });
}
