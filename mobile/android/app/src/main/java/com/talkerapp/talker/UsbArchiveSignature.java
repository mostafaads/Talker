package com.talkerapp.talker;

import java.nio.charset.StandardCharsets;
import java.security.AlgorithmParameters;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.MessageDigest;
import java.security.Signature;
import java.security.interfaces.ECPublicKey;
import java.security.spec.ECGenParameterSpec;
import java.security.spec.ECParameterSpec;
import java.security.spec.X509EncodedKeySpec;

final class UsbArchiveSignature {
    private static final byte[] PREFIX = "Talker USB receipt v1\n".getBytes(StandardCharsets.US_ASCII);

    private UsbArchiveSignature() {}

    static boolean verify(byte[] spki, String fingerprint, byte[] payload, byte[] signature) {
        if (spki.length == 0 || spki.length > 256 || !fingerprint.matches("[0-9a-f]{64}")
                || payload.length == 0 || payload.length > 4096
                || signature.length == 0 || signature.length > 80) {
            return false;
        }

        try {
            byte[] hash = MessageDigest.getInstance("SHA-256").digest(spki);
            StringBuilder hex = new StringBuilder(64);
            for (byte value : hash) {
                hex.append(Character.forDigit((value & 0xff) >>> 4, 16));
                hex.append(Character.forDigit(value & 0xf, 16));
            }
            if (!fingerprint.contentEquals(hex)) {
                return false;
            }

            ECPublicKey publicKey = (ECPublicKey) KeyFactory.getInstance("EC")
                    .generatePublic(new X509EncodedKeySpec(spki));
            AlgorithmParameters parameters = AlgorithmParameters.getInstance("EC");
            parameters.init(new ECGenParameterSpec("secp256r1"));
            ECParameterSpec expected = parameters.getParameterSpec(ECParameterSpec.class);
            ECParameterSpec actual = publicKey.getParams();
            if (actual.getCofactor() != expected.getCofactor()
                    || !actual.getCurve().equals(expected.getCurve())
                    || !actual.getGenerator().equals(expected.getGenerator())
                    || !actual.getOrder().equals(expected.getOrder())) {
                return false;
            }

            Signature verifier = Signature.getInstance("SHA256withECDSA");
            verifier.initVerify(publicKey);
            verifier.update(PREFIX);
            verifier.update(payload);
            return verifier.verify(signature);
        } catch (GeneralSecurityException | IllegalArgumentException error) {
            return false;
        }
    }
}
