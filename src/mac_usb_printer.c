// Copyright (c) 2026, RDR Solutions. All rights reserved.
// Use of this source code is governed by a MIT-style license that can be
// found in the LICENSE file.
//
// Native USB (IOKit) access to printers on macOS.
//
// Does not use CUPS: talks directly to the USB printer-class interface
// (bInterfaceClass = 7) through IOUSBInterfaceInterface, sending raw bytes
// (ZPL / EPL2 / TSPL / PPLA / ESC/POS) to the bulk OUT endpoint.
//
// Sandboxed apps (Mac App Store) need the `com.apple.security.device.usb`
// entitlement.

#if defined(__APPLE__)

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/usb/IOUSBLib.h>
#include <IOKit/usb/USBSpec.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#define MUP_EXPORT __attribute__((visibility("default"))) __attribute__((used))

#define MUP_PRINTER_CLASS 7
#define MUP_WRITE_CHUNK (64 * 1024)

// Return codes (negative = error).
#define MUP_ERR_NOT_FOUND -1
#define MUP_ERR_PLUGIN -2
#define MUP_ERR_OPEN -3
#define MUP_ERR_BUSY -4
#define MUP_ERR_NO_OUT_ENDPOINT -5
#define MUP_ERR_WRITE -6
#define MUP_ERR_READ -7
#define MUP_ERR_ARGS -8

typedef IOUSBInterfaceInterface190 **MupInterface;

// ---------------------------------------------------------------------------
// Registry helpers
// ---------------------------------------------------------------------------

static CFTypeRef mup_search_property(io_service_t service, CFStringRef key) {
  // Looks at the entry itself, then its parents (the USB device).
  return IORegistryEntrySearchCFProperty(
      service, kIOServicePlane, key, kCFAllocatorDefault,
      kIORegistryIterateRecursively | kIORegistryIterateParents);
}

static int mup_get_long(io_service_t service, CFStringRef key, long *out) {
  CFTypeRef ref = mup_search_property(service, key);
  if (ref == NULL) return 0;
  int ok = 0;
  if (CFGetTypeID(ref) == CFNumberGetTypeID()) {
    ok = CFNumberGetValue((CFNumberRef)ref, kCFNumberLongType, out) ? 1 : 0;
  }
  CFRelease(ref);
  return ok;
}

static void mup_get_string(io_service_t service, CFStringRef key, char *buf,
                          size_t buf_len) {
  if (buf_len == 0) return;
  buf[0] = '\0';
  CFTypeRef ref = mup_search_property(service, key);
  if (ref == NULL) return;
  if (CFGetTypeID(ref) == CFStringGetTypeID()) {
    if (!CFStringGetCString((CFStringRef)ref, buf, (CFIndex)buf_len,
                            kCFStringEncodingUTF8)) {
      buf[0] = '\0';
    }
  }
  CFRelease(ref);
}

static void mup_set_err(char *err, int32_t err_len, const char *msg,
                       kern_return_t kr) {
  if (err == NULL || err_len <= 0) return;
  if (kr != 0) {
    snprintf(err, (size_t)err_len, "%s (0x%08x)", msg, (unsigned int)kr);
  } else {
    snprintf(err, (size_t)err_len, "%s", msg);
  }
}

typedef struct {
  long vid;
  long pid;
  long iface;
  long location;
  char serial[128];
  char manufacturer[128];
  char product[128];
} MupPrinterInfo;

static int mup_read_info(io_service_t service, MupPrinterInfo *info) {
  long cls = -1;
  if (!mup_get_long(service, CFSTR("bInterfaceClass"), &cls)) return 0;
  if (cls != MUP_PRINTER_CLASS) return 0;

  memset(info, 0, sizeof(*info));
  mup_get_long(service, CFSTR("idVendor"), &info->vid);
  mup_get_long(service, CFSTR("idProduct"), &info->pid);
  mup_get_long(service, CFSTR("bInterfaceNumber"), &info->iface);
  mup_get_long(service, CFSTR("locationID"), &info->location);
  mup_get_string(service, CFSTR("USB Serial Number"), info->serial,
                sizeof(info->serial));
  mup_get_string(service, CFSTR("USB Vendor Name"), info->manufacturer,
                sizeof(info->manufacturer));
  mup_get_string(service, CFSTR("USB Product Name"), info->product,
                sizeof(info->product));
  return 1;
}

static io_iterator_t mup_interface_iterator(void) {
  // IOUSBHostInterface: USB stack of macOS 10.11+.
  CFMutableDictionaryRef match = IOServiceMatching("IOUSBHostInterface");
  if (match == NULL) return IO_OBJECT_NULL;
  io_iterator_t iter = IO_OBJECT_NULL;
  // MACH_PORT_NULL = default port (kIOMasterPortDefault/kIOMainPortDefault).
  // IOServiceGetMatchingServices consumes the `match` reference.
  if (IOServiceGetMatchingServices(MACH_PORT_NULL, match, &iter) !=
      KERN_SUCCESS) {
    return IO_OBJECT_NULL;
  }
  return iter;
}

// ---------------------------------------------------------------------------
// JSON
// ---------------------------------------------------------------------------

typedef struct {
  char *buf;
  int32_t cap;
  int32_t len;  // total length needed (may exceed cap)
} MupWriter;

static void mup_put(MupWriter *w, const char *s, size_t n) {
  for (size_t i = 0; i < n; i++) {
    if (w->buf != NULL && w->len < w->cap - 1) {
      w->buf[w->len] = s[i];
    }
    w->len++;
  }
}

static void mup_puts(MupWriter *w, const char *s) { mup_put(w, s, strlen(s)); }

static void mup_put_json_string(MupWriter *w, const char *s) {
  mup_put(w, "\"", 1);
  for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
    char esc[8];
    if (*p == '"' || *p == '\\') {
      esc[0] = '\\';
      esc[1] = (char)*p;
      mup_put(w, esc, 2);
    } else if (*p < 0x20) {
      snprintf(esc, sizeof(esc), "\\u%04x", *p);
      mup_puts(w, esc);
    } else {
      mup_put(w, (const char *)p, 1);
    }
  }
  mup_put(w, "\"", 1);
}

// ---------------------------------------------------------------------------
// Exported API
// ---------------------------------------------------------------------------

/// Lists the connected USB printer-class interfaces as JSON:
/// `[{"vid":2655,"pid":128,"iface":0,"location":...,"serial":"...",
///    "manufacturer":"...","product":"..."}]`
///
/// Writes into [buf] (NUL-terminated, truncated when too small) and returns
/// the total length needed, without the NUL. If the result is >= [buf_len],
/// call again with a larger buffer.
MUP_EXPORT int32_t mup_list_printers(char *buf, int32_t buf_len) {
  MupWriter w = {buf, buf_len, 0};
  mup_puts(&w, "[");

  io_iterator_t iter = mup_interface_iterator();
  if (iter != IO_OBJECT_NULL) {
    int first = 1;
    io_service_t service;
    while ((service = IOIteratorNext(iter)) != IO_OBJECT_NULL) {
      MupPrinterInfo info;
      if (mup_read_info(service, &info)) {
        char num[256];
        if (!first) mup_puts(&w, ",");
        first = 0;
        snprintf(num, sizeof(num),
                 "{\"vid\":%ld,\"pid\":%ld,\"iface\":%ld,\"location\":%ld,",
                 info.vid, info.pid, info.iface, info.location);
        mup_puts(&w, num);
        mup_puts(&w, "\"serial\":");
        mup_put_json_string(&w, info.serial);
        mup_puts(&w, ",\"manufacturer\":");
        mup_put_json_string(&w, info.manufacturer);
        mup_puts(&w, ",\"product\":");
        mup_put_json_string(&w, info.product);
        mup_puts(&w, "}");
      }
      IOObjectRelease(service);
    }
    IOObjectRelease(iter);
  }

  mup_puts(&w, "]");
  if (buf != NULL && buf_len > 0) {
    buf[w.len < buf_len ? w.len : buf_len - 1] = '\0';
  }
  return w.len;
}

static io_service_t mup_find_printer(uint16_t vid, uint16_t pid,
                                    const char *serial) {
  io_iterator_t iter = mup_interface_iterator();
  if (iter == IO_OBJECT_NULL) return IO_OBJECT_NULL;

  io_service_t found = IO_OBJECT_NULL;
  io_service_t service;
  while ((service = IOIteratorNext(iter)) != IO_OBJECT_NULL) {
    MupPrinterInfo info;
    int match = mup_read_info(service, &info) && info.vid == vid &&
                info.pid == pid &&
                (serial == NULL || serial[0] == '\0' ||
                 strcmp(serial, info.serial) == 0);
    if (match && found == IO_OBJECT_NULL) {
      found = service;
    } else {
      IOObjectRelease(service);
    }
  }
  IOObjectRelease(iter);
  return found;
}

/// Sends [data] to the printer (vid/pid/serial) and, when [read_len] > 0 and
/// a bulk IN endpoint exists, reads the reply into [read_buf].
///
/// Returns the number of bytes read (>= 0; 0 when nothing was read or the
/// printer did not answer within the timeout) or a MUP_ERR_* code (< 0),
/// with a description in [err].
MUP_EXPORT int32_t mup_transfer(uint16_t vid, uint16_t pid,
                                  const char *serial, const uint8_t *data,
                                  uint32_t data_len, uint8_t *read_buf,
                                  uint32_t read_len, uint32_t timeout_ms,
                                  char *err, int32_t err_len) {
  if (err != NULL && err_len > 0) err[0] = '\0';
  if (data_len > 0 && data == NULL) {
    mup_set_err(err, err_len, "Invalid arguments", 0);
    return MUP_ERR_ARGS;
  }

  io_service_t service = mup_find_printer(vid, pid, serial);
  if (service == IO_OBJECT_NULL) {
    mup_set_err(err, err_len, "USB printer not found", 0);
    return MUP_ERR_NOT_FOUND;
  }

  IOCFPlugInInterface **plugin = NULL;
  SInt32 score = 0;
  kern_return_t kr = IOCreatePlugInInterfaceForService(
      service, kIOUSBInterfaceUserClientTypeID, kIOCFPlugInInterfaceID,
      &plugin, &score);
  IOObjectRelease(service);
  if (kr != KERN_SUCCESS || plugin == NULL) {
    mup_set_err(err, err_len, "Could not access the USB interface", kr);
    return MUP_ERR_PLUGIN;
  }

  MupInterface intf = NULL;
  HRESULT hr = (*plugin)->QueryInterface(
      plugin, CFUUIDGetUUIDBytes(kIOUSBInterfaceInterfaceID190),
      (LPVOID *)&intf);
  IODestroyPlugInInterface(plugin);
  if (hr != S_OK || intf == NULL) {
    mup_set_err(err, err_len, "Could not access the USB interface", (kern_return_t)hr);
    return MUP_ERR_PLUGIN;
  }

  kr = (*intf)->USBInterfaceOpen(intf);
  if (kr != kIOReturnSuccess) {
    (*intf)->Release(intf);
    if (kr == kIOReturnExclusiveAccess) {
      mup_set_err(err, err_len, "Printer is in use by another process", kr);
      return MUP_ERR_BUSY;
    }
    mup_set_err(err, err_len, "Could not open the printer", kr);
    return MUP_ERR_OPEN;
  }

  UInt8 pipe_out = 0;
  UInt8 pipe_in = 0;
  UInt8 num_endpoints = 0;
  (*intf)->GetNumEndpoints(intf, &num_endpoints);
  for (UInt8 i = 1; i <= num_endpoints; i++) {
    UInt8 direction = 0, number = 0, transfer_type = 0, interval = 0;
    UInt16 max_packet = 0;
    if ((*intf)->GetPipeProperties(intf, i, &direction, &number,
                                   &transfer_type, &max_packet,
                                   &interval) != kIOReturnSuccess) {
      continue;
    }
    if (transfer_type != kUSBBulk) continue;
    if (direction == kUSBOut && pipe_out == 0) pipe_out = i;
    if (direction == kUSBIn && pipe_in == 0) pipe_in = i;
  }

  int32_t result = 0;
  if (pipe_out == 0) {
    mup_set_err(err, err_len, "USB OUT endpoint not found", 0);
    result = MUP_ERR_NO_OUT_ENDPOINT;
    goto done;
  }

  uint32_t offset = 0;
  while (offset < data_len) {
    uint32_t chunk = data_len - offset;
    if (chunk > MUP_WRITE_CHUNK) chunk = MUP_WRITE_CHUNK;
    kr = (*intf)->WritePipeTO(intf, pipe_out, (void *)(data + offset), chunk,
                              timeout_ms, timeout_ms);
    if (kr != kIOReturnSuccess) {
      (*intf)->ClearPipeStallBothEnds(intf, pipe_out);
      mup_set_err(err, err_len, "Failed to send data to the printer", kr);
      result = MUP_ERR_WRITE;
      goto done;
    }
    offset += chunk;
  }

  if (read_len > 0 && read_buf != NULL && pipe_in != 0) {
    UInt32 size = read_len;
    kr = (*intf)->ReadPipeTO(intf, pipe_in, read_buf, &size, timeout_ms,
                             timeout_ms);
    if (kr == kIOReturnSuccess) {
      result = (int32_t)size;
    } else {
      // Timeouts are common (write-only printers): not an error.
      (*intf)->ClearPipeStallBothEnds(intf, pipe_in);
      result = 0;
    }
  }

done:
  (*intf)->USBInterfaceClose(intf);
  (*intf)->Release(intf);
  return result;
}

#endif  // __APPLE__
