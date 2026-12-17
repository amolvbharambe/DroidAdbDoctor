package com.droidadbdoctor.app;

import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.hardware.usb.UsbConstants;
import android.hardware.usb.UsbDevice;
import android.hardware.usb.UsbDeviceConnection;
import android.hardware.usb.UsbEndpoint;
import android.hardware.usb.UsbInterface;
import android.hardware.usb.UsbManager;
import android.os.Build;

import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Pure-Java USB-C OTG ADB Host client using Android UsbManager bulkTransfer.
 * Uses separate 24-byte header and <=16KB payload transfers + ZLP required by Linux USB FunctionFS (adbd).
 */
public final class UsbAdbClient {

    public static final String ACTION_USB_PERMISSION = "com.droidadbdoctor.app.USB_PERMISSION";
    private static final int ADB_CLASS = 255;
    private static final int ADB_SUBCLASS = 66;
    private static final int ADB_PROTOCOL = 1;
    private static final int MAX_USBFS_BUFFER = 16384;

    private UsbAdbClient() {}

    public static final class UsbAdbTarget {
        public final UsbDevice device;
        public final UsbInterface adbInterface;
        public final UsbEndpoint epIn;
        public final UsbEndpoint epOut;

        UsbAdbTarget(UsbDevice device, UsbInterface adbInterface, UsbEndpoint epIn, UsbEndpoint epOut) {
            this.device = device;
            this.adbInterface = adbInterface;
            this.epIn = epIn;
            this.epOut = epOut;
        }

        public String displayLabel() {
            String prod = device.getProductName();
            if (prod == null || prod.trim().isEmpty()) prod = "Android USB Device";
            return prod + String.format(Locale.US, " (%04x:%04x)", device.getVendorId(), device.getProductId());
        }
    }

    public static String describeUsbBus(Context ctx) {
        UsbManager mgr = (UsbManager) ctx.getSystemService(Context.USB_SERVICE);
        if (mgr == null) return "USB Host service unavailable on this device.";
        Map<String, UsbDevice> devs = mgr.getDeviceList();
        if (devs == null || devs.isEmpty()) {
            return "USB-C OTG: 0 USB devices detected.\n"
                    + "• Check 1: Use a data USB-C cable (not charge-only).\n"
                    + "• Check 2: Enable Settings -> OTG connection if your phone has an OTG switch.\n"
                    + "• Check 3: Tap phone USB notification -> set 'USB controlled by: This device'.";
        }
        StringBuilder sb = new StringBuilder();
        for (UsbDevice d : devs.values()) {
            if (sb.length() > 0) sb.append('\n');
            sb.append(String.format(Locale.US, "Detected %04x:%04x (%s) — interfaces: ",
                    d.getVendorId(), d.getProductId(),
                    d.getProductName() != null ? d.getProductName() : "USB"));
            for (int i = 0; i < d.getInterfaceCount(); i++) {
                UsbInterface intf = d.getInterface(i);
                if (i > 0) sb.append(", ");
                sb.append(intf.getInterfaceClass()).append("/")
                        .append(intf.getInterfaceSubclass()).append("/")
                        .append(intf.getInterfaceProtocol());
            }
        }
        sb.append("\nNo ADB interface (255/66/1) found — enable 'USB debugging' on the TARGET phone.");
        return sb.toString();
    }

    public static List<UsbAdbTarget> findAdbTargets(Context ctx) {
        List<UsbAdbTarget> found = new ArrayList<>();
        UsbManager mgr = (UsbManager) ctx.getSystemService(Context.USB_SERVICE);
        if (mgr == null) return found;
        Map<String, UsbDevice> devs = mgr.getDeviceList();
        if (devs == null) return found;

        for (UsbDevice dev : devs.values()) {
            for (int i = 0; i < dev.getInterfaceCount(); i++) {
                UsbInterface intf = dev.getInterface(i);
                if (intf.getInterfaceClass() == ADB_CLASS
                        && intf.getInterfaceSubclass() == ADB_SUBCLASS
                        && intf.getInterfaceProtocol() == ADB_PROTOCOL) {
                    UsbEndpoint inEp = null, outEp = null;
                    for (int e = 0; e < intf.getEndpointCount(); e++) {
                        UsbEndpoint ep = intf.getEndpoint(e);
                        if (ep.getType() == UsbConstants.USB_ENDPOINT_XFER_BULK) {
                            if (ep.getDirection() == UsbConstants.USB_DIR_IN) inEp = ep;
                            else if (ep.getDirection() == UsbConstants.USB_DIR_OUT) outEp = ep;
                        }
                    }
                    if (inEp != null && outEp != null) {
                        found.add(new UsbAdbTarget(dev, intf, inEp, outEp));
                        break;
                    }
                }
            }
        }
        return found;
    }

    public static boolean hasPermission(Context ctx, UsbDevice dev) {
        UsbManager mgr = (UsbManager) ctx.getSystemService(Context.USB_SERVICE);
        return mgr != null && dev != null && mgr.hasPermission(dev);
    }

    public static void requestPermission(Context ctx, UsbDevice dev) {
        UsbManager mgr = (UsbManager) ctx.getSystemService(Context.USB_SERVICE);
        if (mgr == null || dev == null) return;
        Intent intent = new Intent(ACTION_USB_PERMISSION);
        intent.setPackage(ctx.getPackageName());
        int flags = PendingIntent.FLAG_UPDATE_CURRENT;
        if (Build.VERSION.SDK_INT >= 31) flags |= PendingIntent.FLAG_MUTABLE;
        mgr.requestPermission(dev, PendingIntent.getBroadcast(ctx, 0, intent, flags));
    }

    public static AdbProtocol.ExecResult exec(Context ctx, UsbAdbTarget target, String serviceCmd, boolean allowPrompt, int timeoutMs) {
        UsbManager mgr = (UsbManager) ctx.getSystemService(Context.USB_SERVICE);
        if (mgr == null || target == null) {
            return new AdbProtocol.ExecResult(false, false, "USB-OTG", 0, null, "No USB-C OTG ADB device selected.");
        }
        if (!mgr.hasPermission(target.device)) {
            requestPermission(ctx, target.device);
            return new AdbProtocol.ExecResult(false, true, target.displayLabel(), 0, null,
                    "Tap 'OK' on the USB permission popup on THIS phone, then retry.");
        }
        final UsbDeviceConnection conn = mgr.openDevice(target.device);
        if (conn == null) {
            return new AdbProtocol.ExecResult(false, false, target.displayLabel(), 0, null,
                    "Failed to open USB connection (check OTG cable & USB role).");
        }
        if (!conn.claimInterface(target.adbInterface, true)) {
            conn.close();
            return new AdbProtocol.ExecResult(false, false, target.displayLabel(), 0, null,
                    "Could not claim USB ADB interface.");
        }

        final byte[] readCache = new byte[MAX_USBFS_BUFFER];
        final int[] cachePos = new int[]{0, 0};
        final int maxOutPacket = Math.max(64, target.epOut.getMaxPacketSize());

        AdbProtocol.Transport transport = new AdbProtocol.Transport() {
            @Override
            public void writePacket(byte[] header24, byte[] payload) throws IOException {
                int hdrSent = conn.bulkTransfer(target.epOut, header24, header24.length, 5000);
                if (hdrSent != header24.length) {
                    throw new IOException("USB header bulk write failed (" + hdrSent + "/" + header24.length + ")");
                }
                if (payload != null && payload.length > 0) {
                    int off = 0;
                    while (off < payload.length) {
                        int n = Math.min(MAX_USBFS_BUFFER, payload.length - off);
                        byte[] slice = (off == 0 && n == payload.length)
                                ? payload
                                : java.util.Arrays.copyOfRange(payload, off, off + n);
                        int sent = conn.bulkTransfer(target.epOut, slice, slice.length, 5000);
                        if (sent <= 0) throw new IOException("USB payload bulk write failed (" + sent + ")");
                        off += sent;
                    }
                    if (payload.length % maxOutPacket == 0) {
                        conn.bulkTransfer(target.epOut, new byte[0], 0, 2000);
                    }
                }
            }

            @Override
            public void readFully(byte[] buf, int offset, int len, int readTimeoutMs) throws IOException {
                int got = 0;
                long deadline = System.currentTimeMillis() + Math.max(4000, readTimeoutMs);
                while (got < len) {
                    if (cachePos[0] < cachePos[1]) {
                        int copy = Math.min(cachePos[1] - cachePos[0], len - got);
                        System.arraycopy(readCache, cachePos[0], buf, offset + got, copy);
                        cachePos[0] += copy;
                        got += copy;
                        continue;
                    }
                    long remain = deadline - System.currentTimeMillis();
                    if (remain <= 0) throw new IOException("USB ADB read timeout");
                    int n = conn.bulkTransfer(target.epIn, readCache, readCache.length, (int) Math.min(remain, 8000L));
                    if (n < 0) {
                        if (System.currentTimeMillis() >= deadline) throw new IOException("USB ADB read timeout (" + n + ")");
                        try { Thread.sleep(15); } catch (InterruptedException ignored) {}
                        continue;
                    }
                    if (n == 0) {
                        try { Thread.sleep(5); } catch (InterruptedException ignored) {}
                        continue;
                    }
                    cachePos[0] = 0;
                    cachePos[1] = n;
                }
            }

            @Override
            public void close() {
                try { conn.releaseInterface(target.adbInterface); } catch (Throwable ignored) {}
                try { conn.close(); } catch (Throwable ignored) {}
            }

            @Override
            public String endpointLabel() { return target.displayLabel(); }
        };

        return AdbProtocol.executeService(ctx, transport, serviceCmd, allowPrompt, timeoutMs);
    }
}
