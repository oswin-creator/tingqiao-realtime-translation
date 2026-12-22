package cn.tingqiao.companion;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.ProgressDialog;
import android.content.ClipData;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.provider.Settings;
import android.widget.Toast;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Locale;

public final class AppUpdater {
    public static final String REPO_URL = "https://github.com/oswin-creator/tingqiao-realtime-translation";
    public static final String RELEASES_URL = REPO_URL + "/releases/latest";
    private static final String API = "https://api.github.com/repos/oswin-creator/tingqiao-realtime-translation/releases/latest";
    private static final int INSTALL_PERMISSION = 4713;
    private final Activity activity;
    private String pendingName;
    private boolean waitingForPermission;
    private volatile boolean cancelled, destroyed, busy;
    private volatile HttpURLConnection connection;
    private ProgressDialog progress;

    AppUpdater(Activity activity, Bundle state) {
        this.activity = activity;
        if (state != null) {
            pendingName = state.getString("updatePending");
            waitingForPermission = state.getBoolean("updateWaitingPerm", false);
        }
    }

    void save(Bundle state) {
        state.putString("updatePending", pendingName);
        state.putBoolean("updateWaitingPerm", waitingForPermission);
    }

    void destroy() {
        destroyed = true;
        cancel();
        if (progress != null) {
            progress.dismiss();
            progress = null;
        }
    }

    void onResume() {
        if (waitingForPermission && pendingName != null && !destroyed) {
            if (android.os.Build.VERSION.SDK_INT < 26 || activity.getPackageManager().canRequestPackageInstalls()) {
                waitingForPermission = false;
                install();
            }
        }
    }

    void openGitHub(String url) {
        try {
            activity.startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)));
        } catch (Exception e) {
            message("无法打开浏览器，请访问：" + url);
        }
    }

    private void cancel() {
        cancelled = true;
        HttpURLConnection c = connection;
        if (c != null) c.disconnect();
    }

    private void ui(Runnable action) {
        activity.runOnUiThread(() -> {
            if (!destroyed && !activity.isFinishing()) action.run();
        });
    }

    private void message(String text) {
        Toast.makeText(activity, text, Toast.LENGTH_LONG).show();
    }

    private String currentVersion() throws Exception {
        return activity.getPackageManager().getPackageInfo(activity.getPackageName(), 0).versionName;
    }

    private HttpURLConnection open(String address, boolean isApi) throws Exception {
        String current = address;
        for (int hops = 0; hops < 6; hops++) {
            if (cancelled) throw new Exception("已取消");
            URL url = new URL(current);
            if (!"https".equalsIgnoreCase(url.getProtocol())) throw new Exception("下载地址不安全");
            HttpURLConnection c = (HttpURLConnection) url.openConnection();
            connection = c;
            c.setInstanceFollowRedirects(false);
            c.setConnectTimeout(20000);
            c.setReadTimeout(30000);
            c.setRequestProperty("Accept", isApi ? "application/vnd.github+json" : "*/*");
            c.setRequestProperty("User-Agent", "TingQiao-Android/" + currentVersion());
            int code = c.getResponseCode();
            if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
                String location = c.getHeaderField("Location");
                c.disconnect();
                connection = null;
                if (location == null || location.isEmpty()) throw new Exception("重定向地址无效");
                current = new URL(url, location).toString();
                isApi = false;
                continue;
            }
            if (code != 200) {
                c.disconnect();
                connection = null;
                throw new Exception("服务器返回 " + code);
            }
            if (!"https".equalsIgnoreCase(c.getURL().getProtocol())) {
                c.disconnect();
                connection = null;
                throw new Exception("下载地址不安全");
            }
            return c;
        }
        throw new Exception("重定向次数过多");
    }

    private String readText(String address, int max, boolean isApi) throws Exception {
        Exception lastError = null;
        for (int attempt = 0; attempt < 2; attempt++) {
            if (cancelled) throw new Exception("已取消");
            HttpURLConnection c = null;
            try {
                c = open(address, isApi);
                try (InputStream in = c.getInputStream(); ByteArrayOutputStream out = new ByteArrayOutputStream()) {
                    byte[] bytes = new byte[8192];
                    int n;
                    while ((n = in.read(bytes)) != -1) {
                        if (cancelled) throw new Exception("已取消");
                        if (out.size() + n > max) throw new Exception("数据过大");
                        out.write(bytes, 0, n);
                    }
                    return out.toString("UTF-8");
                }
            } catch (Exception e) {
                lastError = e;
                if (cancelled || attempt == 1) throw e;
            } finally {
                if (c != null) c.disconnect();
                connection = null;
            }
        }
        throw lastError != null ? lastError : new Exception("网络请求失败");
    }

    void check() {
        if (busy) return;
        busy = true;
        cancelled = false;
        message("正在检查更新…");
        new Thread(() -> {
            try {
                String current = currentVersion();
                UpdateInfo release = UpdateInfo.parseRelease(readText(API, 2 * 1024 * 1024, true));
                ui(() -> {
                    busy = false;
                    if (release == null || UpdateInfo.compareVersions(release.version, current) <= 0) {
                        message("当前已是最新版本（" + current + "）");
                        return;
                    }
                    new AlertDialog.Builder(activity)
                        .setTitle("发现新版本 " + release.version)
                        .setMessage("当前版本：" + current + "\n安装包大小：" + size(release.size) + "\n\n如自动下载较慢，也可直接打开 GitHub 手动下载。")
                        .setNeutralButton("前往 GitHub", (d, w) -> openGitHub(RELEASES_URL))
                        .setNegativeButton("取消", null)
                        .setPositiveButton("下载并安装", (d, w) -> download(release))
                        .show();
                });
            } catch (Exception e) {
                ui(() -> {
                    busy = false;
                    showFailureDialog("检查更新失败", error(e), null);
                });
            }
        }, "update-check").start();
    }

    private void showFailureDialog(String title, String reason, UpdateInfo retryInfo) {
        AlertDialog.Builder builder = new AlertDialog.Builder(activity)
            .setTitle(title)
            .setMessage(reason + "\n\n如遇 GitHub 网络波动，可点下方直接去项目主页手动下载 APK。")
            .setPositiveButton("前往 GitHub 下载", (d, w) -> openGitHub(RELEASES_URL))
            .setNegativeButton("关闭", null);
        if (retryInfo != null) {
            builder.setNeutralButton("重试", (d, w) -> download(retryInfo));
        }
        builder.show();
    }

    private static String size(long value) {
        return value <= 0 ? "未知" : String.format(Locale.CHINA, "%.2f MB", value / 1048576.0);
    }

    private static String error(Exception e) {
        return e.getMessage() == null || e.getMessage().isEmpty() ? "请检查网络后重试" : e.getMessage();
    }

    private void download(UpdateInfo info) {
        if (busy) return;
        busy = true;
        cancelled = false;
        progress = new ProgressDialog(activity);
        progress.setTitle("下载更新 " + info.version);
        progress.setProgressStyle(ProgressDialog.STYLE_HORIZONTAL);
        progress.setMax(100);
        progress.setMessage("正在获取校验信息…");
        progress.setCancelable(false);
        progress.setButton(ProgressDialog.BUTTON_NEGATIVE, "取消", (dialog, which) -> cancel());
        progress.show();
        new Thread(() -> {
            File file = null;
            boolean success = false;
            try {
                if (info.sumsUrl == null || info.sumsUrl.isEmpty()) throw new Exception("缺少 SHA256SUMS.txt，无法验证安装包");
                String expected = UpdateInfo.checksum(readText(info.sumsUrl, 1024 * 1024, false), info.name);
                if (expected == null) throw new Exception("未找到有效的安装包校验值");
                File dir = new File(activity.getCacheDir(), "updates");
                if (!dir.isDirectory() && !dir.mkdirs()) throw new Exception("无法创建下载目录");
                File[] old = dir.listFiles();
                if (old != null) {
                    for (File f : old) {
                        if (f.getName().endsWith(".apk")) f.delete();
                    }
                }
                file = new File(dir, info.name);
                ui(() -> {
                    if (progress != null) progress.setMessage("正在连接下载服务器…");
                });
                downloadFileWithRetry(info, file);
                if (cancelled) throw new Exception("已取消");
                ui(() -> {
                    if (progress != null) progress.setMessage("正在校验安装包…");
                });
                if (!UpdateInfo.verify(file, expected)) throw new Exception("安装包 SHA-256 校验失败");
                if (cancelled) throw new Exception("已取消");
                success = true;
                final String name = info.name;
                ui(() -> {
                    busy = false;
                    if (progress != null) {
                        progress.dismiss();
                        progress = null;
                    }
                    pendingName = name;
                    install();
                });
            } catch (Exception e) {
                if (!cancelled) {
                    ui(() -> {
                        busy = false;
                        if (progress != null) {
                            progress.dismiss();
                            progress = null;
                        }
                        showFailureDialog("下载或校验失败", error(e), info);
                    });
                } else {
                    ui(() -> {
                        busy = false;
                        if (progress != null) {
                            progress.dismiss();
                            progress = null;
                        }
                    });
                }
            } finally {
                if (!success && file != null) file.delete();
            }
        }, "update-download").start();
    }

    private void downloadFileWithRetry(UpdateInfo info, File file) throws Exception {
        Exception lastError = null;
        for (int attempt = 0; attempt < 2; attempt++) {
            if (cancelled) throw new Exception("已取消");
            HttpURLConnection c = null;
            try {
                c = open(info.url, false);
                try (InputStream in = c.getInputStream(); FileOutputStream out = new FileOutputStream(file)) {
                    long total = info.size > 0 ? info.size : c.getContentLengthLong();
                    long downloaded = 0, last = 0;
                    byte[] bytes = new byte[32768];
                    int n;
                    while ((n = in.read(bytes)) != -1) {
                        if (cancelled) throw new Exception("已取消");
                        out.write(bytes, 0, n);
                        downloaded += n;
                        if (System.currentTimeMillis() - last > 180) {
                            last = System.currentTimeMillis();
                            final long done = downloaded, length = total;
                            ui(() -> {
                                if (progress != null) {
                                    progress.setProgress(length > 0 ? (int) Math.min(100, done * 100.0 / length) : 0);
                                    progress.setMessage("已下载 " + size(done) + (length > 0 ? " / " + size(length) : ""));
                                }
                            });
                        }
                    }
                    if (total > 0 && downloaded != total) throw new Exception("下载不完整");
                    return;
                }
            } catch (Exception e) {
                lastError = e;
                if (file.exists()) file.delete();
                if (cancelled || attempt == 1) throw e;
            } finally {
                if (c != null) c.disconnect();
                connection = null;
            }
        }
        throw lastError != null ? lastError : new Exception("下载失败");
    }

    private void install() {
        if (pendingName == null) return;
        if (android.os.Build.VERSION.SDK_INT >= 26 && !activity.getPackageManager().canRequestPackageInstalls()) {
            waitingForPermission = true;
            new AlertDialog.Builder(activity)
                .setTitle("允许安装更新")
                .setMessage("请在系统设置中允许听桥安装未知应用，打开开关后返回即可继续安装。")
                .setNegativeButton("取消", (d, w) -> {
                    pendingName = null;
                    waitingForPermission = false;
                })
                .setOnCancelListener(d -> {
                    pendingName = null;
                    waitingForPermission = false;
                })
                .setPositiveButton("去设置", (d, w) -> {
                    try {
                        activity.startActivityForResult(
                            new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + activity.getPackageName())),
                            INSTALL_PERMISSION);
                    } catch (Exception e) {
                        pendingName = null;
                        waitingForPermission = false;
                        showFailureDialog("无法打开安装权限设置", "请手动前往系统设置允许安装，或前往 GitHub 下载安装包。", null);
                    }
                })
                .show();
            return;
        }
        waitingForPermission = false;
        Uri uri = new Uri.Builder().scheme("content").authority("cn.tingqiao.companion.updateprovider").appendPath(pendingName).build();
        try {
            Intent intent = new Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
            intent.setClipData(ClipData.newRawUri("", uri));
            activity.startActivity(intent);
            pendingName = null;
        } catch (Exception primaryError) {
            try {
                Intent fallback = new Intent(Intent.ACTION_INSTALL_PACKAGE)
                    .setData(uri)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
                fallback.setClipData(ClipData.newRawUri("", uri));
                activity.startActivity(fallback);
                pendingName = null;
            } catch (Exception e) {
                pendingName = null;
                showFailureDialog("无法打开系统安装器", "请前往 GitHub 下载 APK 后由系统文件管理器安装。", null);
            }
        }
    }

    boolean onActivityResult(int request) {
        if (request != INSTALL_PERMISSION) return false;
        if (pendingName != null && (android.os.Build.VERSION.SDK_INT < 26 || activity.getPackageManager().canRequestPackageInstalls())) {
            waitingForPermission = false;
            install();
        }
        return true;
    }
}
