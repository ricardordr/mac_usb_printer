// Copyright (c) 2026, RDR Solutions. All rights reserved.
// Use of this source code is governed by a MIT-style license that can be
// found in the LICENSE file.

// FFI bindings for `src/mac_usb_printer.c` (the native asset exists on macOS
// only).
@DefaultAsset('package:mac_usb_printer/src/bindings.dart')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

@Native<Int32 Function(Pointer<Utf8>, Int32)>(symbol: 'mup_list_printers')
external int mupListPrinters(Pointer<Utf8> buf, int bufLen);

@Native<
  Int32 Function(
    Uint16,
    Uint16,
    Pointer<Utf8>,
    Pointer<Uint8>,
    Uint32,
    Pointer<Uint8>,
    Uint32,
    Uint32,
    Pointer<Utf8>,
    Int32,
  )
>(symbol: 'mup_transfer')
external int mupTransfer(
  int vid,
  int pid,
  Pointer<Utf8> serial,
  Pointer<Uint8> data,
  int dataLen,
  Pointer<Uint8> readBuf,
  int readLen,
  int timeoutMs,
  Pointer<Utf8> err,
  int errLen,
);
