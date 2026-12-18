// Copyright (c) 2026, RDR Solutions. All rights reserved.
// Use of this source code is governed by a MIT-style license that can be
// found in the LICENSE file.

import 'package:mac_usb_printer/mac_usb_printer.dart';
import 'package:test/test.dart';

void main() {
  test('UsbPrinterDevice.fromJson and displayName', () {
    final d = UsbPrinterDevice.fromJson({
      'vid': 0x0A5F,
      'pid': 0x0080,
      'iface': 0,
      'location': 123,
      'serial': ' 52J1 ',
      'manufacturer': 'Zebra Technologies',
      'product': 'ZTC GC420t',
    });
    expect(d.address.toString(), 'USB:0A5F:0080:52J1');
    expect(d.displayName, 'Zebra Technologies ZTC GC420t (S/N 52J1)');
  });

  test('unsupported platforms do not touch FFI', () {
    if (MacUsbPrinter.isSupported) return;
    expect(MacUsbPrinter.listPrinters(), isEmpty);
    final r = MacUsbPrinter.transfer(
      const UsbPrinterAddress(vendorId: 1, productId: 2),
      [1, 2, 3],
    );
    expect(r.isUnsupported, isTrue);
  });
}
