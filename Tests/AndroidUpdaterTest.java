import cn.tingqiao.companion.UpdateInfo;
import java.io.File;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;

public class AndroidUpdaterTest {
    private static int count;
    private static void check(boolean value, String message) { count++; if(!value)throw new AssertionError(message); }
    public static void main(String[] args) throws Exception {
        check(UpdateInfo.compareVersions("0.3.7","0.3.8")<0,"older");
        check(UpdateInfo.compareVersions("0.3.10","0.3.9")>0,"numeric segments");
        check(UpdateInfo.compareVersions("0.3.7","0.3.7")==0,"equal");
        check(UpdateInfo.compareVersions("0.3.7.0","0.3.7")==0,"trailing zero");
        String name="TingQiao-Captions-Android-0.3.8.apk";
        String json="{\"draft\":false,\"prerelease\":false,\"assets\":[{\"name\":\""+name+"\",\"browser_download_url\":\"https://example.com/app.apk\",\"size\":123},{\"name\":\"SHA256SUMS.txt\",\"browser_download_url\":\"https://example.com/sums\"}]}";
        UpdateInfo info=UpdateInfo.parseRelease(json);
        check(info.version.equals("0.3.8") && info.name.equals(name) && info.size==123,"release asset");
        check(info.url.equals("https://example.com/app.apk") && info.sumsUrl.equals("https://example.com/sums"),"release URLs");
        check(UpdateInfo.parseRelease(json.replace("\"draft\":false","\"draft\":true"))==null,"ignore draft");
        check(UpdateInfo.parseRelease(json.replace("\"prerelease\":false","\"prerelease\":true"))==null,"ignore prerelease");
        String hash="ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
        String sums=hash+"  "+name+"\n"+"0".repeat(64)+"  other.apk\n";
        check(hash.equals(UpdateInfo.checksum(sums,name)),"parse checksum");
        check(hash.equals(UpdateInfo.checksum(hash+" *"+name,name)),"binary checksum");
        check(UpdateInfo.checksum(sums,"missing.apk")==null,"missing checksum");
        check(UpdateInfo.checksum(sums+"0".repeat(64)+"  "+name,name)==null,"conflicting checksums");
        File file=File.createTempFile("android-updater-test", ".apk");
        try {
            Files.write(file.toPath(),"abc".getBytes(StandardCharsets.UTF_8));
            check(UpdateInfo.verify(file,hash),"matching sha256");
            check(!UpdateInfo.verify(file,"0".repeat(64)),"mismatching sha256");
            check(!UpdateInfo.verify(file,null),"missing sha256");
        } finally { Files.deleteIfExists(file.toPath()); }
        System.out.println("AndroidUpdaterTest: "+count+" checks PASS");
    }
}
