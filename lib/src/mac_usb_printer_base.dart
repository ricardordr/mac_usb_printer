// Copyright (c) 2026, RDR Solutions. All rights reserved.
// Use of this source code is governed by a MIT-style license that can be
// found in the LICENSE file.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io' show Platform;

import 'package:ffi/ffi.dart';

import 'bindings.dart' as native;
import 'usb_printer_address.dart';

/// A connected USB printer-class interface (bInterfaceClass = 7).
class UsbPrinterDevice {
  final int vendorId;
  final int productId;
  final int interfaceNumber;

  /// IOKit locationID (identifies the physical port).
  final int locationId;
  final String serial;
  final String manufacturer;
  final String product;

  const UsbPrinterDevice({
    required this.vendorId,
    required this.productId,
    required this.interfaceNumber,
    required this.locationId,
    required this.serial,
    required this.manufacturer,
    required this.product,
  });

  factory UsbPrinterDevice.fromJson(Map<String, dynamic> json) =>
      UsbPrinterDevice(
        vendorId: (json['vid'] as num?)?.toInt() ?? 0,
        productId: (json['pid'] as num?)?.toInt() ?? 0,
        interfaceNumber: (json['iface'] as num?)?.toInt() ?? 0,
        locationId: (json['location'] as num?)?.toInt() ?? 0,
        serial: (json['serial'] as String?)?.trim() ?? '',
        manufacturer: (json['manufacturer'] as String?)?.trim() ?? '',
        product: (json['product'] as String?)?.trim() ?? '',
      );

  /// Address to store and later pass to [MacUsbPrinter.transfer].
  UsbPrinterAddress get address => UsbPrinterAddress(
    vendorId: vendorId,
    productId: productId,
    serial: serial,
  );

  /// Human readable name, e.g. `Zebra Technologies ZTC GC420t (S/N 123)`.
  String get displayName {
    final name = [manufacturer, product].where((s) => s.isNotEmpty).join(' ');
    final base = name.isEmpty ? 'USB printer' : name;
    return serial.isEmpty ? base : '$base (S/N $serial)';
  }

  @override
  String toString() => '$displayName [$address]';
}

/// Result of [MacUsbPrinter.transfer].
class UsbTransferResult {
  /// Bytes read (>= 0) or a negative error code (see [MacUsbPrinter]).
  final int code;

  /// Error description (empty on success).
  final String message;

  /// Bytes read from the printer, when a read was requested.
  final List<int> response;

  const UsbTransferResult(this.code, this.message, this.response);

  bool get isSuccess => code >= 0;
  bool get isNotFound => code == MacUsbPrinter.errNotFound;
  bool get isBusy => code == MacUsbPrinter.errBusy;
  bool get isUnsupported => code == MacUsbPrinter.errUnsupported;

  @override
  String toString() => isSuccess
      ? 'UsbTransferResult(ok, read=${response.length})'
      : 'UsbTransferResult($code, $message)';
}

/// Raw USB printing on macOS through IOKit.
///
/// All calls are synchronous and bounded by the given timeout.
class MacUsbPrinter {
  static const int errNotFound = -1;
  static const int errPlugin = -2;
  static const int errOpen = -3;
  static const int errBusy = -4;
  static const int errNoOutEndpoint = -5;
  static const int errWrite = -6;
  static const int errRead = -7;
  static const int errArgs = -8;
  static const int errUnsupported = -100;

  /// The native asset is built for macOS only.
  static bool get isSupported => Platform.isMacOS;

  /// Lists the connected USB printers (empty when unsupported).
  static List<UsbPrinterDevice> listPrinters() {
    if (!isSupported) return const [];

    var capacity = 8 * 1024;
    for (var attempt = 0; attempt < 3; attempt++) {
      final buf = calloc<Uint8>(capacity);
      try {
        final needed = native.mupListPrinters(buf.cast<Utf8>(), capacity);
        if (needed < capacity) {
          final json = buf.cast<Utf8>().toDartString(length: needed);
          final decoded = jsonDecode(json) as List<dynamic>;
          return decoded
              .whereType<Map<String, dynamic>>()
              .map(UsbPrinterDevice.fromJson)
              .toList();
        }
        capacity = needed + 1;
      } finally {
        calloc.free(buf);
      }
    }
    return const [];
  }

  /// Sends [data] to the printer at [address] and, when [readLength] > 0,
  /// reads up to [readLength] bytes back (e.g. a status reply).
  ///
  /// [timeout] applies to each write/read step.
  static UsbTransferResult transfer(
    UsbPrinterAddress address,
    List<int> data, {
    int readLength = 0,
    Duration timeout = const Duration(seconds: 5),
  }) {
    if (!isSupported) {
      return const UsbTransferResult(
        errUnsupported,
        'Direct USB printing is only supported on macOS',
        [],
      );
    }

    const errLen = 512;
    return using((Arena arena) {
      final serial = address.serial.toNativeUtf8(allocator: arena);
      final dataPtr = arena<Uint8>(data.isEmpty ? 1 : data.length);
      if (data.isNotEmpty) {
        dataPtr.asTypedList(data.length).setAll(0, data);
      }
      final readPtr = arena<Uint8>(readLength <= 0 ? 1 : readLength);
      final errPtr = arena<Uint8>(errLen);

      final code = native.mupTransfer(
        address.vendorId,
        address.productId,
        serial,
        dataPtr,
        data.length,
        readPtr,
        readLength < 0 ? 0 : readLength,
        timeout.inMilliseconds,
        errPtr.cast<Utf8>(),
        errLen,
      );

      final message = code < 0 ? errPtr.cast<Utf8>().toDartString() : '';
      final response = code > 0
          ? List<int>.from(readPtr.asTypedList(code))
          : const <int>[];
      return UsbTransferResult(code, message, response);
    });
  }
}
