package cn.tingqiao.companion;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.io.FileInputStream;
import java.math.BigInteger;
import java.security.MessageDigest;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public final class UpdateInfo {
    private static final Pattern APK = Pattern.compile("^TingQiao-Captions-Android-([0-9]+(?:\\.[0-9]+)+)\\.apk$");
    public final String version, name, url, sumsUrl;
    public final long size;
    private UpdateInfo(String version, String name, String url, long size, String sumsUrl) {
        this.version=version; this.name=name; this.url=url; this.size=size; this.sumsUrl=sumsUrl;
    }
    public static int compareVersions(String a, String b) {
        if (!a.matches("[0-9]+(?:\\.[0-9]+)*") || !b.matches("[0-9]+(?:\\.[0-9]+)*")) throw new IllegalArgumentException("Invalid version");
        String[] x=a.split("\\."), y=b.split("\\.");
        for (int i=0; i<Math.max(x.length,y.length); i++) {
            int result=new BigInteger(i<x.length?x[i]:"0").compareTo(new BigInteger(i<y.length?y[i]:"0"));
            if (result!=0) return result;
        }
        return 0;
    }
    public static UpdateInfo parseRelease(String json) throws Exception {
        JSONObject release=new JSONObject(json);
        if (release.optBoolean("draft") || release.optBoolean("prerelease")) return null;
        JSONArray assets=release.getJSONArray("assets");
        String version=null, name=null, url=null, sums=null; long size=0;
        for (int i=0;i<assets.length();i++) {
            JSONObject asset=assets.getJSONObject(i); String n=asset.optString("name");
            Matcher m=APK.matcher(n);
            if (m.matches() && (version==null || compareVersions(m.group(1),version)>0)) {
                version=m.group(1); name=n; url=asset.getString("browser_download_url"); size=asset.optLong("size",0);
            } else if (n.equals("SHA256SUMS.txt")) sums=asset.getString("browser_download_url");
        }
        if (version==null) throw new IllegalArgumentException("未找到安卓安装包");
        return new UpdateInfo(version,name,url,size,sums);
    }
    public static String checksum(String sums, String filename) {
        Pattern line=Pattern.compile("^([0-9a-fA-F]{64})[ \\t]+[* ]?(.+)$");
        String found=null;
        for (String row:sums.split("\\r?\\n")) {
            Matcher m=line.matcher(row);
            if (m.matches() && m.group(2).equals(filename)) {
                String value=m.group(1).toLowerCase(java.util.Locale.US);
                if (found!=null && !found.equals(value)) return null;
                found=value;
            }
        }
        return found;
    }
    public static boolean verify(File file, String expected) throws Exception {
        if (expected==null || !expected.matches("(?i)[0-9a-f]{64}")) return false;
        MessageDigest digest=MessageDigest.getInstance("SHA-256");
        try (FileInputStream in=new FileInputStream(file)) {
            byte[] buffer=new byte[32768]; int count;
            while ((count=in.read(buffer))!=-1) digest.update(buffer,0,count);
        }
        StringBuilder actual=new StringBuilder();
        for (byte b:digest.digest()) actual.append(String.format(java.util.Locale.US,"%02x",b & 255));
        return MessageDigest.isEqual(actual.toString().getBytes("US-ASCII"),expected.toLowerCase(java.util.Locale.US).getBytes("US-ASCII"));
    }
}
