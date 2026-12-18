// Copyright (c) 2026, RDR Solutions. All rights reserved.
// Use of this source code is governed by a MIT-style license that can be
// found in the LICENSE file.

import 'dart:convert';

import 'package:mac_usb_printer/mac_usb_printer.dart';

/// Lists the connected USB printers and prints a ZPL test label on the first.
void main() {
  final printers = MacUsbPrinter.listPrinters();
  if (printers.isEmpty) {
    print('No USB printer found.');
    return;
  }
  for (final p in printers) {
    print(p);
  }

  const zpl = '^XA^FO50,50^A0N,40,40^FDmac_usb_printer^FS^XZ';
  final result = MacUsbPrinter.transfer(
    printers.first.address,
    utf8.encode(zpl),
  );
  print(result);
}
