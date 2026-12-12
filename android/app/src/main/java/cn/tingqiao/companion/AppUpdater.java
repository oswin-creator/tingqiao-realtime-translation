package cn.tingqiao.companion;

import android.app.Activity;
import android.app.AlertDialog;
import android.app.ProgressDialog;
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
    private static final String API="https://api.github.com/repos/oswin-creator/tingqiao-realtime-translation/releases/latest";
    private static final int INSTALL_PERMISSION=4713;
    private final Activity activity;
    private String pendingName;
    private volatile boolean cancelled, destroyed, busy;
    private volatile HttpURLConnection connection;
    private ProgressDialog progress;
    AppUpdater(Activity activity, Bundle state) { this.activity=activity; if(state!=null) pendingName=state.getString("updatePending"); }
    void save(Bundle state) { state.putString("updatePending",pendingName); }
    void destroy() { destroyed=true; cancel(); if(progress!=null) progress.dismiss(); }
    private void cancel() { cancelled=true; HttpURLConnection c=connection; if(c!=null)c.disconnect(); }
    private void ui(Runnable action) { activity.runOnUiThread(()->{ if(!destroyed && !activity.isFinishing()) action.run(); }); }
    private void message(String text) { Toast.makeText(activity,text,Toast.LENGTH_LONG).show(); }
    private String currentVersion() throws Exception { return activity.getPackageManager().getPackageInfo(activity.getPackageName(),0).versionName; }
    private HttpURLConnection open(String address) throws Exception {
        URL url=new URL(address);
        if (!"https".equalsIgnoreCase(url.getProtocol())) throw new Exception("下载地址不安全");
        HttpURLConnection c=(HttpURLConnection)url.openConnection(); connection=c;
        c.setConnectTimeout(15000); c.setReadTimeout(15000);
        c.setRequestProperty("Accept","application/vnd.github+json");
        c.setRequestProperty("User-Agent","TingQiao-Android/"+currentVersion());
        if (c.getResponseCode()!=200) throw new Exception("服务器返回 "+c.getResponseCode());
        if (!"https".equalsIgnoreCase(c.getURL().getProtocol())) throw new Exception("下载地址不安全");
        return c;
    }
    private String readText(String address,int max) throws Exception {
        HttpURLConnection c=open(address);
        try (InputStream in=c.getInputStream(); ByteArrayOutputStream out=new ByteArrayOutputStream()) {
            byte[] bytes=new byte[8192]; int n;
            while ((n=in.read(bytes))!=-1) { if(cancelled) throw new Exception("已取消"); if(out.size()+n>max)throw new Exception("数据过大"); out.write(bytes,0,n); }
            return out.toString("UTF-8");
        } finally { c.disconnect(); connection=null; }
    }
    void check() {
        if(busy) return;
        busy=true; cancelled=false; message("正在检查更新…");
        new Thread(()->{
            try {
                String current=currentVersion(); UpdateInfo release=UpdateInfo.parseRelease(readText(API,2*1024*1024));
                ui(()->{
                    busy=false;
                    if(release==null || UpdateInfo.compareVersions(release.version,current)<=0) { message("当前已是最新版本（"+current+"）"); return; }
                    new AlertDialog.Builder(activity).setTitle("发现新版本 "+release.version)
                        .setMessage("当前版本："+current+"\n安装包大小："+size(release.size))
                        .setNegativeButton("取消",null).setPositiveButton("下载并安装",(d,w)->download(release)).show();
                });
            } catch(Exception e) { ui(()->{busy=false; message("检查更新失败："+error(e));}); }
        },"update-check").start();
    }
    private static String size(long value) { return value<=0?"未知":String.format(Locale.CHINA,"%.1f MB",value/1048576.0); }
    private static String error(Exception e) { return e.getMessage()==null?"请检查网络后重试":e.getMessage(); }
    private void download(UpdateInfo info) {
        if(busy)return;
        busy=true; cancelled=false;
        progress=new ProgressDialog(activity); progress.setTitle("下载更新"); progress.setProgressStyle(ProgressDialog.STYLE_HORIZONTAL);
        progress.setMax(100); progress.setMessage("正在准备…"); progress.setCancelable(false);
        progress.setButton(ProgressDialog.BUTTON_NEGATIVE,"取消",(dialog,which)->cancel()); progress.show();
        new Thread(()->{
            File file=null; boolean success=false;
            try {
                if(info.sumsUrl==null || info.sumsUrl.isEmpty()) throw new Exception("缺少 SHA256SUMS.txt，无法验证安装包");
                String expected=UpdateInfo.checksum(readText(info.sumsUrl,1024*1024),info.name);
                if(expected==null) throw new Exception("未找到有效的安装包校验值");
                File dir=new File(activity.getCacheDir(),"updates");
                if(!dir.isDirectory() && !dir.mkdirs())throw new Exception("无法创建下载目录");
                File[] old=dir.listFiles(); if(old!=null)for(File f:old)if(f.getName().endsWith(".apk") && !f.delete())throw new Exception("无法清理旧安装包");
                file=new File(dir,info.name);
                HttpURLConnection c=open(info.url);
                try (InputStream in=c.getInputStream(); FileOutputStream out=new FileOutputStream(file)) {
                    long total=info.size>0?info.size:c.getContentLengthLong(), downloaded=0, last=0; byte[] bytes=new byte[32768]; int n;
                    while ((n=in.read(bytes))!=-1) {
                        if(cancelled)throw new Exception("已取消");
                        out.write(bytes,0,n); downloaded+=n;
                        if(System.currentTimeMillis()-last>200) {
                            last=System.currentTimeMillis(); final long done=downloaded, length=total;
                            ui(()->{ if(progress!=null) { progress.setProgress(length>0?(int)Math.min(100,done*100.0/length):0); progress.setMessage("已下载 "+size(done)+(length>0?" / "+size(length):"")); } });
                        }
                    }
                    if(total>0 && downloaded!=total)throw new Exception("下载不完整");
                } finally { c.disconnect(); connection=null; }
                if(cancelled)throw new Exception("已取消");
                ui(()->{if(progress!=null)progress.setMessage("正在校验安装包…");});
                if(!UpdateInfo.verify(file,expected))throw new Exception("安装包 SHA-256 校验失败");
                if(cancelled)throw new Exception("已取消");
                success=true; final String name=info.name;
                ui(()->{busy=false; if(progress!=null){progress.dismiss();progress=null;} pendingName=name; install();});
            } catch(Exception e) {
                if(!cancelled)ui(()->{busy=false; if(progress!=null){progress.dismiss();progress=null;} message("更新失败："+error(e));});
                else ui(()->{busy=false; if(progress!=null){progress.dismiss();progress=null;}});
            } finally { if(!success && file!=null)file.delete(); }
        },"update-download").start();
    }
    private void install() {
        if(pendingName==null)return;
        if(android.os.Build.VERSION.SDK_INT>=26 && !activity.getPackageManager().canRequestPackageInstalls()) {
            new AlertDialog.Builder(activity).setTitle("允许安装更新").setMessage("请在系统设置中允许听桥安装应用，返回后继续安装。")
                .setNegativeButton("取消",(d,w)->pendingName=null).setOnCancelListener(d->pendingName=null)
                .setPositiveButton("去设置",(d,w)->{
                    try { activity.startActivityForResult(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+activity.getPackageName())),INSTALL_PERMISSION); }
                    catch(Exception e){pendingName=null;message("无法打开安装权限设置");}
                }).show();
            return;
        }
        Uri uri=new Uri.Builder().scheme("content").authority("cn.tingqiao.companion.updateprovider").appendPath(pendingName).build();
        try {
            Intent intent=new Intent(Intent.ACTION_VIEW).setDataAndType(uri,"application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
            activity.startActivity(intent); pendingName=null;
        } catch(Exception e) { pendingName=null; message("无法打开系统安装器"); }
    }
    boolean onActivityResult(int request) {
        if(request!=INSTALL_PERMISSION)return false;
        if(pendingName!=null && activity.getPackageManager().canRequestPackageInstalls()) install();
        else { pendingName=null; message("未允许安装应用，更新已暂停"); }
        return true;
    }
}
