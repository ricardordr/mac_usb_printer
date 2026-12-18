// Copyright (c) 2026, RDR Solutions. All rights reserved.
// Use of this source code is governed by a MIT-style license that can be
// found in the LICENSE file.

import 'package:mac_usb_printer/usb_printer_address.dart';
import 'package:test/test.dart';

void main() {
  group('UsbPrinterAddress', () {
    test('parses vid and pid', () {
      final a = UsbPrinterAddress.tryParse('USB:0A5F:0080');
      expect(a, const UsbPrinterAddress(vendorId: 0x0A5F, productId: 0x0080));
    });

    test('parses serial and lowercase input', () {
      final a = UsbPrinterAddress.tryParse(' usb:0a5f:0080:52J1:23 ');
      expect(a?.vendorId, 0x0A5F);
      expect(a?.productId, 0x0080);
      expect(a?.serial, '52J1:23');
    });

    test('toString normalizes', () {
      const a = UsbPrinterAddress(
        vendorId: 0xa5f,
        productId: 0x80,
        serial: 'X',
      );
      expect(a.toString(), 'USB:0A5F:0080:X');
      expect(UsbPrinterAddress.tryParse(a.toString()), a);
    });

    test('rejects invalid input', () {
      expect(UsbPrinterAddress.tryParse(null), isNull);
      expect(UsbPrinterAddress.tryParse('192.168.0.10:9100'), isNull);
      expect(UsbPrinterAddress.tryParse('USB:0A5F'), isNull);
      expect(UsbPrinterAddress.tryParse('USB:ZZZZ:0080'), isNull);
      expect(UsbPrinterAddress.tryParse('USB:10000:0080'), isNull);
    });

    test('isUsbAddress', () {
      expect(UsbPrinterAddress.isUsbAddress('USB:0A5F:0080'), isTrue);
      expect(UsbPrinterAddress.isUsbAddress('ZDesigner GC420t'), isFalse);
    });
  });
}
