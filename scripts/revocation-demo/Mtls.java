/*
 * SPDX-License-Identifier: Apache-2.0
 * © Crown Copyright 2026. This work has been developed by the National Digital Twin Programme and is legally
 * attributed to the UK's Department for Business, Innovation, Science and Trade (BIST) as the governing entity.
 */

import java.io.FileInputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyStore;
import java.security.cert.X509Certificate;
import java.time.Duration;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/**
 * Minimal mTLS HTTP client for the local revocation demo (localhost only, server certificate not verified).
 * Env: KS (PKCS12 path), KS_PASS. Args: METHOD URL [body-file|-] [Header: value]...
 * A body file "@form:k=v&k2=v2" sends a form. Prints "HTTP <status>" then the body.
 */
public class Mtls {
    public static void main(String[] args) throws Exception {
        String method = args[0];
        String url = args[1];
        KeyStore ks = KeyStore.getInstance("PKCS12");
        char[] pass = System.getenv("KS_PASS").toCharArray();
        try (FileInputStream in = new FileInputStream(System.getenv("KS"))) {
            ks.load(in, pass);
        }
        KeyManagerFactory kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        kmf.init(ks, pass);
        TrustManager[] trustAll = {new X509TrustManager() {
            public void checkClientTrusted(X509Certificate[] c, String a) {}
            public void checkServerTrusted(X509Certificate[] c, String a) {}
            public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
        }};
        SSLContext ssl = SSLContext.getInstance("TLS");
        ssl.init(kmf.getKeyManagers(), trustAll, null);
        System.setProperty("jdk.internal.httpclient.disableHostnameVerification", "true");
        HttpClient client = HttpClient.newBuilder().sslContext(ssl).connectTimeout(Duration.ofSeconds(10)).build();

        HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(url)).timeout(Duration.ofSeconds(30));
        HttpRequest.BodyPublisher body = HttpRequest.BodyPublishers.noBody();
        int headersFrom = 2;
        if (args.length > 2 && (args[2].startsWith("@form:") || args[2].startsWith("@file:"))) {
            String a = args[2];
            headersFrom = 3;
            if (a.startsWith("@form:")) {
                body = HttpRequest.BodyPublishers.ofString(a.substring(6));
                b.header("Content-Type", "application/x-www-form-urlencoded");
            } else {
                body = HttpRequest.BodyPublishers.ofByteArray(Files.readAllBytes(Path.of(a.substring(6))));
            }
        }
        for (int i = headersFrom; i < args.length; i++) {
            int c = args[i].indexOf(':');
            b.header(args[i].substring(0, c).trim(), args[i].substring(c + 1).trim());
        }
        b.method(method, body);
        HttpResponse<byte[]> r = client.send(b.build(), HttpResponse.BodyHandlers.ofByteArray());
        String out = System.getenv("OUT");
        System.out.println("HTTP " + r.statusCode());
        if (out != null) {
            Files.write(Path.of(out), r.body());
        } else {
            System.out.println(new String(r.body()));
        }
    }
}
