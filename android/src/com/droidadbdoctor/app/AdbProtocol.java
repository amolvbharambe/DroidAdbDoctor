package com.droidadbdoctor.app;

import android.content.Context;
import android.util.Base64;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.math.BigInteger;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.interfaces.RSAPublicKey;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.X509EncodedKeySpec;

import javax.crypto.Cipher;

/**
 * Shared pure-Java ADB framing + RSA-2048 auth protocol used by TCP and USB-C OTG transports.
 * Supports separate header/payload writes required by Linux USB FunctionFS (adbd USB transport).
 */
public final class AdbProtocol {

    private static final int A_CNXN = 0x4e584e43;
    private static final int A_AUTH = 0x48545541;
    private static final int A_OPEN = 0x4e45504f;
    private static final int A_OKAY = 0x59414b4f;
    private static final int A_CLSE = 0x45534c43;
    private static final int A_WRTE = 0x45545257;

    private static final int AUTH_TOKEN = 1;
    private static final int AUTH_SIGNATURE = 2;
    private static final int AUTH_RSAPUBLICKEY = 3;
    private static final int ADB_VERSION = 0x01000001;
    private static final int MAX_DATA = 256 * 1024;
    private static final int MAX_PACKET = 4 * 1024 * 1024;
    private static final int RSANUMWORDS = 64;

    private static final String PRIV_KEY = "dad_adb_priv.der";
    private static final String PUB_KEY = "dad_adb_pub.der";

    private static final byte[] SHA1_DIGEST_INFO_PREFIX = new byte[]{
            0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2b, 0x0e,
            0x03, 0x02, 0x1a, 0x05, 0x00, 0x04, 0x14
    };

    private static final Object KEY_LOCK = new Object();
    private static int nextLocalId = 1;

    private AdbProtocol() {}

    public interface Transport {
        void writePacket(byte[] header24, byte[] payload) throws IOException;
        void readFully(byte[] buf, int offset, int len, int timeoutMs) throws IOException;
        void close();
        String endpointLabel();
    }

    public static final class ExecResult {
        public final boolean ok;
        public final boolean needsPrompt;
        public final String endpoint;
        public final long latencyMs;
        public final byte[] stdout;
        public final String message;

        public ExecResult(boolean ok, boolean needsPrompt, String endpoint, long latencyMs, byte[] stdout, String message) {
            this.ok = ok;
            this.needsPrompt = needsPrompt;
            this.endpoint = endpoint != null ? endpoint : "";
            this.latencyMs = latencyMs;
            this.stdout = stdout != null ? stdout : new byte[0];
            this.message = message != null ? message : "";
        }

        public String stdoutText() {
            return new String(stdout, StandardCharsets.UTF_8).trim();
        }
    }

    public static ExecResult executeService(Context ctx, Transport transport, String serviceCmd, boolean allowPrompt, int timeoutMs) {
        long t0 = System.currentTimeMillis();
        boolean sentPubKey = false;
        String stage = "CNXN";
        try {
            KeyPair kp = loadOrCreateKeyPair(ctx);
            sendFrame(transport, A_CNXN, ADB_VERSION, MAX_DATA, "host::\0".getBytes(StandardCharsets.UTF_8));
            AdbPacket reply = readPacket(transport, allowPrompt ? Math.max(timeoutMs, 15000) : timeoutMs);

            int authRounds = 0;
            while (reply.command == A_AUTH && reply.arg0 == AUTH_TOKEN && authRounds < 3) {
                authRounds++;
                if (authRounds == 1) {
                    stage = "AUTH_SIG";
                    byte[] sig = signToken(kp.getPrivate(), reply.payload);
                    sendFrame(transport, A_AUTH, AUTH_SIGNATURE, 0, sig);
                    reply = readPacket(transport, timeoutMs);
                } else {
                    if (!allowPrompt) {
                        return new ExecResult(false, true, transport.endpointLabel(),
                                System.currentTimeMillis() - t0, null,
                                "Approve debugging prompt on target phone ('Always allow' -> Allow).");
                    }
                    stage = "AUTH_PUBKEY";
                    sentPubKey = true;
                    byte[] pub = encodePublicKey((RSAPublicKey) kp.getPublic());
                    sendFrame(transport, A_AUTH, AUTH_RSAPUBLICKEY, 0, pub);
                    reply = readPacket(transport, Math.max(timeoutMs, 25000));
                }
            }

            if (reply.command != A_CNXN) {
                return new ExecResult(false, false, transport.endpointLabel(),
                        System.currentTimeMillis() - t0, null,
                        "[" + stage + "] Target ADB rejected handshake (cmd=0x" + Integer.toHexString(reply.command) + ")");
            }

            stage = "STREAM";
            byte[] outBytes = runStream(transport, serviceCmd, timeoutMs);
            return new ExecResult(true, false, transport.endpointLabel(),
                    System.currentTimeMillis() - t0, outBytes, "OK");
        } catch (IOException ioe) {
            long dt = System.currentTimeMillis() - t0;
            String msg = ioe.getMessage() != null ? ioe.getMessage() : ioe.getClass().getSimpleName();
            if (sentPubKey && msg.toLowerCase().contains("timeout")) {
                return new ExecResult(false, true, transport.endpointLabel(), dt, null,
                        "Waiting for confirmation on target phone: tap 'Allow' on debugging dialog, then retry.");
            }
            return new ExecResult(false, false, transport.endpointLabel(), dt, null, "[" + stage + "] " + msg);
        } catch (Exception e) {
            return new ExecResult(false, false, transport.endpointLabel(),
                    System.currentTimeMillis() - t0, null,
                    "[" + stage + "] " + (e.getMessage() != null ? e.getMessage() : e.getClass().getSimpleName()));
        } finally {
            transport.close();
        }
    }

    private static byte[] runStream(Transport transport, String serviceCmd, int timeoutMs) throws IOException {
        int localId = nextLocalId++;
        if (nextLocalId > 100000) nextLocalId = 1;
        String svc = (serviceCmd.startsWith("shell:") || serviceCmd.startsWith("exec:") || serviceCmd.startsWith("tcpip:"))
                ? serviceCmd : ("shell:" + serviceCmd);
        sendFrame(transport, A_OPEN, localId, 0, (svc + "\0").getBytes(StandardCharsets.UTF_8));

        ByteArrayOutputStream captured = new ByteArrayOutputStream();
        int remoteId = 0;
        while (true) {
            AdbPacket pkt = readPacket(transport, timeoutMs);
            if (pkt.command == A_OKAY) {
                if (pkt.arg1 == localId) remoteId = pkt.arg0;
            } else if (pkt.command == A_WRTE) {
                if (pkt.arg1 == localId) {
                    remoteId = pkt.arg0;
                    if (pkt.payload.length > 0) captured.write(pkt.payload);
                    sendFrame(transport, A_OKAY, localId, remoteId, null);
                }
            } else if (pkt.command == A_CLSE) {
                if (pkt.arg1 == localId || (remoteId != 0 && pkt.arg0 == remoteId)) {
                    sendFrame(transport, A_CLSE, localId, remoteId != 0 ? remoteId : pkt.arg0, null);
                    break;
                }
            }
        }
        return captured.toByteArray();
    }

    private static final class AdbPacket {
        final int command, arg0, arg1;
        final byte[] payload;
        AdbPacket(int c, int a0, int a1, byte[] p) {
            command = c; arg0 = a0; arg1 = a1; payload = p != null ? p : new byte[0];
        }
    }

    private static void sendFrame(Transport t, int cmd, int arg0, int arg1, byte[] payload) throws IOException {
        byte[] data = payload != null ? payload : new byte[0];
        int sum = 0;
        for (byte b : data) sum += (b & 0xFF);
        ByteBuffer hdr = ByteBuffer.allocate(24).order(ByteOrder.LITTLE_ENDIAN);
        hdr.putInt(cmd).putInt(arg0).putInt(arg1).putInt(data.length).putInt(sum).putInt(cmd ^ 0xFFFFFFFF);
        t.writePacket(hdr.array(), data);
    }

    private static AdbPacket readPacket(Transport t, int timeoutMs) throws IOException {
        byte[] hdrBytes = new byte[24];
        t.readFully(hdrBytes, 0, 24, timeoutMs);
        ByteBuffer hdr = ByteBuffer.wrap(hdrBytes).order(ByteOrder.LITTLE_ENDIAN);
        int cmd = hdr.getInt(), arg0 = hdr.getInt(), arg1 = hdr.getInt(), len = hdr.getInt();
        hdr.getInt();
        int magic = hdr.getInt();
        if (magic != (cmd ^ 0xFFFFFFFF) || len < 0 || len > MAX_PACKET) {
            throw new IOException("Invalid ADB frame (cmd=0x" + Integer.toHexString(cmd) + ")");
        }
        byte[] payload = new byte[len];
        if (len > 0) t.readFully(payload, 0, len, timeoutMs);
        return new AdbPacket(cmd, arg0, arg1, payload);
    }

    private static KeyPair loadOrCreateKeyPair(Context ctx) throws Exception {
        synchronized (KEY_LOCK) {
            File priv = new File(ctx.getFilesDir(), PRIV_KEY);
            File pub = new File(ctx.getFilesDir(), PUB_KEY);
            if (priv.isFile() && pub.isFile() && priv.length() > 128 && pub.length() > 64) {
                try {
                    KeyFactory kf = KeyFactory.getInstance("RSA");
                    return new KeyPair(
                            kf.generatePublic(new X509EncodedKeySpec(readFileBytes(pub))),
                            kf.generatePrivate(new PKCS8EncodedKeySpec(readFileBytes(priv))));
                } catch (Throwable ignored) {}
            }
            KeyPairGenerator kpg = KeyPairGenerator.getInstance("RSA");
            kpg.initialize(2048);
            KeyPair kp = kpg.generateKeyPair();
            writeFileBytes(priv, kp.getPrivate().getEncoded());
            writeFileBytes(pub, kp.getPublic().getEncoded());
            return kp;
        }
    }

    private static byte[] signToken(PrivateKey privateKey, byte[] token) throws Exception {
        byte[] digestInfo = new byte[SHA1_DIGEST_INFO_PREFIX.length + token.length];
        System.arraycopy(SHA1_DIGEST_INFO_PREFIX, 0, digestInfo, 0, SHA1_DIGEST_INFO_PREFIX.length);
        System.arraycopy(token, 0, digestInfo, SHA1_DIGEST_INFO_PREFIX.length, token.length);
        try {
            Cipher cipher = Cipher.getInstance("RSA/ECB/PKCS1Padding");
            cipher.init(Cipher.ENCRYPT_MODE, privateKey);
            return cipher.doFinal(digestInfo);
        } catch (Exception fallback) {
            Signature sig = Signature.getInstance("NONEwithRSA");
            sig.initSign(privateKey);
            sig.update(digestInfo);
            return sig.sign();
        }
    }

    private static byte[] encodePublicKey(RSAPublicKey pub) {
        BigInteger n = pub.getModulus();
        BigInteger r32 = BigInteger.ONE.shiftLeft(32);
        int n0inv = r32.subtract(n.mod(r32).modInverse(r32)).intValue();
        BigInteger rr = BigInteger.ONE.shiftLeft(4096).mod(n);

        ByteBuffer struct = ByteBuffer.allocate(524).order(ByteOrder.LITTLE_ENDIAN);
        struct.putInt(RSANUMWORDS);
        struct.putInt(n0inv);
        struct.put(toReversedExact256(n));
        struct.put(toReversedExact256(rr));
        struct.putInt(pub.getPublicExponent().intValue());
        String b64 = Base64.encodeToString(struct.array(), Base64.NO_WRAP);
        return (b64 + " droidadbdoctor@android\0").getBytes(StandardCharsets.UTF_8);
    }

    private static byte[] toReversedExact256(BigInteger val) {
        byte[] be = val.toByteArray();
        byte[] exact = new byte[256];
        if (be.length > 256) System.arraycopy(be, be.length - 256, exact, 0, 256);
        else System.arraycopy(be, 0, exact, 256 - be.length, be.length);
        byte[] reversed = new byte[256];
        for (int i = 0; i < 256; i++) reversed[i] = exact[255 - i];
        return reversed;
    }

    private static byte[] readFileBytes(File f) throws IOException {
        ByteArrayOutputStream baos = new ByteArrayOutputStream();
        try (FileInputStream fis = new FileInputStream(f)) {
            byte[] buf = new byte[4096];
            int n;
            while ((n = fis.read(buf)) != -1) baos.write(buf, 0, n);
        }
        return baos.toByteArray();
    }

    private static void writeFileBytes(File f, byte[] data) throws IOException {
        try (FileOutputStream fos = new FileOutputStream(f)) { fos.write(data); }
    }
}
