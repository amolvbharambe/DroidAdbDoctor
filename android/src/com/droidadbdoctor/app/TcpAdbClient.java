package com.droidadbdoctor.app;

import android.content.Context;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;

/**
 * Pure-Java ADB-over-TCP client for IP:Port and :5555 connections.
 */
public final class TcpAdbClient {

    private TcpAdbClient() {}

    public static AdbProtocol.ExecResult exec(Context ctx, String hostPort, String serviceCmd, boolean allowPrompt, int timeoutMs) {
        String raw = hostPort != null ? hostPort.trim() : "";
        if (raw.isEmpty()) {
            return new AdbProtocol.ExecResult(false, false, "", 0, null, "Enter target IP:Port (e.g. 192.0.2.10:5555)");
        }
        String host = raw;
        int port = 5555;
        int colon = raw.lastIndexOf(':');
        if (colon > 0 && colon < raw.length() - 1) {
            host = raw.substring(0, colon).trim();
            try { port = Integer.parseInt(raw.substring(colon + 1).trim()); }
            catch (NumberFormatException e) {
                return new AdbProtocol.ExecResult(false, false, raw, 0, null, "Invalid port in '" + raw + "'");
            }
        }
        final String endpoint = host + ":" + port;
        final Socket socket = new Socket();
        try {
            socket.connect(new InetSocketAddress(host, port), Math.min(timeoutMs, 6000));
            socket.setTcpNoDelay(true);
            socket.setSoTimeout(timeoutMs);
            final DataInputStream dis = new DataInputStream(socket.getInputStream());
            final OutputStream os = socket.getOutputStream();

            AdbProtocol.Transport t = new AdbProtocol.Transport() {
                @Override
                public void writePacket(byte[] header24, byte[] payload) throws IOException {
                    if (payload == null || payload.length == 0) {
                        os.write(header24);
                    } else {
                        byte[] combined = new byte[header24.length + payload.length];
                        System.arraycopy(header24, 0, combined, 0, header24.length);
                        System.arraycopy(payload, 0, combined, header24.length, payload.length);
                        os.write(combined);
                    }
                    os.flush();
                }

                @Override
                public void readFully(byte[] buf, int off, int len, int readTimeoutMs) throws IOException {
                    socket.setSoTimeout(Math.max(3000, readTimeoutMs));
                    dis.readFully(buf, off, len);
                }

                @Override public void close() { try { socket.close(); } catch (Throwable ignored) {} }
                @Override public String endpointLabel() { return endpoint; }
            };
            return AdbProtocol.executeService(ctx, t, serviceCmd, allowPrompt, timeoutMs);
        } catch (IOException e) {
            try { socket.close(); } catch (Throwable ignored) {}
            return new AdbProtocol.ExecResult(false, false, endpoint, 0, null,
                    "TCP connect failed: " + (e.getMessage() != null ? e.getMessage() : e.getClass().getSimpleName()));
        }
    }
}
