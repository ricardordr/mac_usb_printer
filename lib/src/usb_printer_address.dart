// Copyright (c) 2026, RDR Solutions. All rights reserved.
// Use of this source code is governed by a MIT-style license that can be
// found in the LICENSE file.

/// Address of a directly attached USB printer: `USB:VVVV:PPPP[:SERIAL]`
/// (vendor and product ids in hex).
///
/// Examples: `USB:0A5F:0080`, `USB:0A5F:0080:52J123456789`.
class UsbPrinterAddress {
  /// Prefix of every address.
  static const String prefix = 'USB:';

  /// USB vendor id (idVendor).
  final int vendorId;

  /// USB product id (idProduct).
  final int productId;

  /// USB serial number; empty matches any device with the same vid/pid.
  final String serial;

  const UsbPrinterAddress({
    required this.vendorId,
    required this.productId,
    this.serial = '',
  });

  /// Whether [value] starts with [prefix] (case-insensitive).
  static bool isUsbAddress(String? value) =>
      value != null && value.trim().toUpperCase().startsWith(prefix);

  /// Parses [value], returning `null` when it is not a valid address.
  static UsbPrinterAddress? tryParse(String? value) {
    if (!isUsbAddress(value)) return null;
    final rest = value!.trim().substring(prefix.length);
    final parts = rest.split(':');
    if (parts.length < 2) return null;
    final vid = int.tryParse(parts[0].trim(), radix: 16);
    final pid = int.tryParse(parts[1].trim(), radix: 16);
    if (vid == null || pid == null) return null;
    if (vid < 0 || vid > 0xFFFF || pid < 0 || pid > 0xFFFF) return null;
    final serial = parts.length > 2 ? parts.sublist(2).join(':').trim() : '';
    return UsbPrinterAddress(vendorId: vid, productId: pid, serial: serial);
  }

  static String _hex(int v) =>
      v.toRadixString(16).padLeft(4, '0').toUpperCase();

  @override
  String toString() =>
      '$prefix${_hex(vendorId)}:${_hex(productId)}'
      '${serial.isEmpty ? '' : ':$serial'}';

  @override
  bool operator ==(Object other) =>
      other is UsbPrinterAddress &&
      other.vendorId == vendorId &&
      other.productId == productId &&
      other.serial == serial;

  @override
  int get hashCode => Object.hash(vendorId, productId, serial);
}
