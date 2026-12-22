package cn.tingqiao.companion;

import android.app.Activity;
import android.os.Bundle;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.View;
import android.view.WindowManager;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.webkit.WebResourceRequest;
import android.widget.*;
import java.net.URI;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothAdapter;
import android.content.Intent;
import java.util.*;
import org.json.*;
import java.util.regex.Pattern;

public class MainActivity extends Activity {
    private WebView web;
    private AppUpdater updater;
    private String origin;
    private String pairing;
    private BleCaptionClient ble;
    private boolean blePage=false, bleScanPage=false, followBle=true, bleOriginal=true, bleHasMore=false, bleLoadingMore=false;
    private int bleCaptionLimit = 200;
    private int blePrependHeight = -1;
    private static final int[] CAPTION_SIZES = {16, 20, 24, 28, 34, 40};
    private int captionSize = 24;
    private TextView bleStatus, bleTimer;
    private LinearLayout bleTimerBar;
    private Double bleTimerEnd=null;
    private long bleClockOffset=0;
    private double bleLastServerNow=Double.NaN;
    private final android.os.Handler timerHandler=new android.os.Handler(android.os.Looper.getMainLooper());
    private final Runnable timerTick=new Runnable(){public void run(){drawBleTimer();timerHandler.postDelayed(this,1000);}};
    private void drawBleTimer(){
        if(bleTimerBar==null)return;
        boolean visible=blePage && bleTimerEnd!=null;bleTimerBar.setVisibility(visible?View.VISIBLE:View.GONE);
        if(!visible)return;
        long seconds=Math.max(0,(long)Math.ceil((bleTimerEnd*1000-System.currentTimeMillis()-bleClockOffset)/1000.0));
        long hours=seconds/3600, minutes=seconds%3600/60, remaining=seconds%60;
        bleTimer.setText(hours>0?String.format(java.util.Locale.US,"%d:%02d:%02d",hours,minutes,remaining):String.format(java.util.Locale.US,"%02d:%02d",minutes,remaining));
        bleTimer.setTextColor(seconds<=300?Color.rgb(166,99,33):ACCENT);
    }
    private void chooseBleExtension(){
        String[] choices={"+15 分钟","+30 分钟","+60 分钟","改为不限时长"};int[] values={15,30,60,0};
        new android.app.AlertDialog.Builder(this).setItems(choices,(dialog,which)->{if(!ble.extendTimer(values[which]))Toast.makeText(this,"延长失败，请检查蓝牙连接",Toast.LENGTH_SHORT).show();}).show();
    }
    private EditText bleCode;
    private LinearLayout bleDevices, bleRows;
    private ScrollView bleScroll;
    private AssistantPanel assistantPanel;
    private String assistantRequestId = "";
    private final Set<String> foundAddresses=new HashSet<>();
    private final LinkedHashMap<String,JSONObject> bleCaptions=new LinkedHashMap<>();
    private final Map<String,View> bleCards=new HashMap<>();
    private final Map<String,String> bleCardContents=new HashMap<>();
    private final int INK = Color.rgb(36,43,66), MUTED = Color.rgb(133,140,164), ACCENT = Color.rgb(100,94,225), BG = Color.rgb(246,247,252);
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        updater = new AppUpdater(this, state);
        getWindow().setStatusBarColor(BG); getWindow().setNavigationBarColor(BG);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
        // Keep the display on while the companion is visible; release it when backgrounded.
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        pairing = getPreferences(MODE_PRIVATE).getString("pairing", "");
        int savedCaptionSize = getPreferences(MODE_PRIVATE).getInt("captionSize", 24);
        for (int size : CAPTION_SIZES) if (size == savedCaptionSize) captionSize = size;
        ble=new BleCaptionClient(this,new BleCaptionClient.Listener(){
            public void status(String value){if(bleStatus!=null)bleStatus.setText(value);}
            public void found(BluetoothDevice device,String name){addBleDevice(device,name);}
            public void update(JSONObject value){applyBluetoothUpdate(value);}
            public void remember(BluetoothDevice device,JSONObject value){rememberComputer(device,value);}
            public void assistantUnavailable(String id){
                if(assistantPanel!=null && assistantRequestId.equals(id))assistantPanel.update("Mac 暂时无法接收问答，请确认听桥已更新。",false);
            }
        });
        timerHandler.post(timerTick);
        showPairing();
    }
    @Override public void setContentView(View content) {
        FrameLayout safe=new FrameLayout(this);safe.setBackgroundColor(BG);
        safe.addView(content,new FrameLayout.LayoutParams(-1,-1));
        safe.setOnApplyWindowInsetsListener((v,insets)->{
            int left=insets.getSystemWindowInsetLeft(),top=insets.getSystemWindowInsetTop(),right=insets.getSystemWindowInsetRight(),bottom=insets.getSystemWindowInsetBottom();
            if(v.getPaddingLeft()!=left || v.getPaddingTop()!=top || v.getPaddingRight()!=right || v.getPaddingBottom()!=bottom)v.setPadding(left,top,right,bottom);
            return android.os.Build.VERSION.SDK_INT>=30?android.view.WindowInsets.CONSUMED:insets.consumeSystemWindowInsets();
        });
        super.setContentView(safe);safe.requestApplyInsets();
    }
    private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }
    private TextView text(String value, int size, int color, boolean bold) {
        TextView view = new TextView(this); view.setText(value); view.setTextSize(size); view.setTextColor(color); view.setLineSpacing(dp(5),1);
        if(bold) view.setTypeface(Typeface.DEFAULT,Typeface.BOLD); return view;
    }
    private GradientDrawable rounded(int color, int radius) { GradientDrawable d = new GradientDrawable(); d.setColor(color); d.setCornerRadius(dp(radius)); return d; }
    private GradientDrawable outlined(int color, int radius, int stroke) {
        GradientDrawable shape = rounded(color, radius);
        shape.setStroke(dp(1), stroke);
        return shape;
    }
    private LinearLayout column(int horizontal, int vertical) {
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        layout.setPadding(dp(horizontal), dp(vertical), dp(horizontal), dp(vertical));
        return layout;
    }
    private LinearLayout card(LinearLayout page) {
        LinearLayout group = column(16, 15);
        group.setBackground(outlined(Color.WHITE, 17, Color.rgb(231, 229, 244)));
        page.addView(group, new LinearLayout.LayoutParams(-1, -2));
        return group;
    }
    private void identity(LinearLayout page, String title, String subtitle) {
        LinearLayout heading = new LinearLayout(this);
        heading.setGravity(android.view.Gravity.CENTER_VERTICAL);
        TextView mark = text("听", 21, Color.WHITE, true);
        mark.setGravity(android.view.Gravity.CENTER);
        mark.setBackground(rounded(ACCENT, 13));
        LinearLayout.LayoutParams icon = new LinearLayout.LayoutParams(dp(44), dp(44));
        icon.rightMargin = dp(11);
        heading.addView(mark, icon);
        LinearLayout words = column(0, 0);
        words.addView(text(title, 22, INK, true));
        words.addView(text(subtitle, 12, MUTED, false));
        heading.addView(words, new LinearLayout.LayoutParams(0, -2, 1));
        page.addView(heading);
    }
    private void spacedAction(LinearLayout group, Button button, int gap) {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, dp(48));
        params.topMargin = dp(gap);
        group.addView(button, params);
    }
    private void showPairing() {
        getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        if(ble!=null)ble.disconnect();blePage=false;bleScanPage=false;bleStatus=null;assistantPanel=null;assistantRequestId="";
        if(web != null) { web.destroy(); web = null; }
        ScrollView scroll = new ScrollView(this); scroll.setBackgroundColor(BG);
        LinearLayout box = column(20, 28); scroll.addView(box);
        identity(box, "听桥 · 随身字幕", "连接 Mac，查看字幕和会议问答");
        LinearLayout topLinks=new LinearLayout(this);topLinks.setGravity(android.view.Gravity.RIGHT | android.view.Gravity.CENTER_VERTICAL);
        Button github=action("GitHub 项目 ↗"); github.setTextSize(12); github.setOnClickListener(v->updater.openGitHub(AppUpdater.REPO_URL));
        Button update=action("检查更新"); update.setTextSize(12); update.setOnClickListener(v->updater.check());
        LinearLayout.LayoutParams ghParams=new LinearLayout.LayoutParams(dp(116),dp(36)); ghParams.rightMargin=dp(8);
        topLinks.addView(github,ghParams);
        topLinks.addView(update,new LinearLayout.LayoutParams(dp(90),dp(36)));
        LinearLayout.LayoutParams topRowParams=new LinearLayout.LayoutParams(-1,-2); topRowParams.topMargin=dp(10);
        box.addView(topLinks,topRowParams);
        addSpace(box,12);
        LinearLayout wifi = card(box);
        wifi.addView(text("Wi-Fi 连接", 17, INK, true));
        wifi.addView(text("手机和 Mac 连到同一个网络。", 12, MUTED, false));
        Button scanQr=action("扫码连接 Wi-Fi 字幕");
        scanQr.setTextColor(Color.WHITE);scanQr.setBackground(rounded(ACCENT,12));
        spacedAction(wifi, scanQr, 12);
        scanQr.setOnClickListener(v->startActivityForResult(new Intent(this,ScanActivity.class),43));
        addSpace(wifi,14);wifi.addView(text("也可粘贴 Mac 上的完整配对链接",12,MUTED,false));
        addSpace(wifi,6);
        EditText address = new EditText(this); address.setSingleLine(false); address.setMinLines(2); address.setTextSize(13); address.setTextColor(INK); address.setPadding(dp(12),dp(9),dp(12),dp(9)); address.setHint("http://192.168.x.x:端口/#配对码"); address.setText(pairing); address.setBackground(outlined(BG,10,Color.rgb(231,229,244))); address.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_VARIATION_URI | android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS); wifi.addView(address,new LinearLayout.LayoutParams(-1,-2));
        Button connect = action("用链接连接"); spacedAction(wifi,connect,8);
        connect.setOnClickListener(new View.OnClickListener(){ @Override public void onClick(View v) { String value = address.getText().toString().trim(); if(!valid(value)) { Toast.makeText(MainActivity.this,"请粘贴完整的局域网配对链接，包含 # 后的配对码",Toast.LENGTH_LONG).show(); return; } pairing=value; getPreferences(MODE_PRIVATE).edit().putString("pairing",pairing).apply(); showCaptions(value); }});
        addSpace(box,12);
        LinearLayout bluetoothCard = card(box);
        bluetoothCard.addView(text("蓝牙连接",17,INK,true));
        bluetoothCard.addView(text("无需 Wi-Fi，可直接连接附近的 Mac。",12,MUTED,false));
        Button bluetooth=action("查找附近的 Mac");spacedAction(bluetoothCard,bluetooth,10);
        bluetooth.setOnClickListener(v->showBluetooth());
        addSpace(box,17); box.addView(text("在 Mac 的「手机字幕」里打开对应连接方式。请勿分享配对链接或配对码。",12,MUTED,false));
        setContentView(scroll);
    }
    private void addSpace(LinearLayout box,int value) { View view = new View(this); box.addView(view,new LinearLayout.LayoutParams(1,dp(value))); }
    private boolean valid(String value) { return PairingLink.valid(value); }
    private void showCaptions(String value) {
        if (!valid(value)) return;
        String html;
        try (java.io.InputStream input = getAssets().open("phone.html")) {
            URI uri = new URI(value);
            origin = uri.getScheme()+"://"+uri.getHost()+":"+uri.getPort();
            java.io.ByteArrayOutputStream bytes = new java.io.ByteArrayOutputStream();
            byte[] buffer = new byte[4096];
            for (int count; (count = input.read(buffer)) != -1;) bytes.write(buffer, 0, count);
            html = bytes.toString("UTF-8").replace("const appToken='';", "const appToken='"+uri.getFragment()+"';");
        } catch(Exception error) {
            Toast.makeText(this,"无法打开字幕页面",Toast.LENGTH_SHORT).show();
            return;
        }
        if(getCurrentFocus()!=null)((android.view.inputmethod.InputMethodManager)getSystemService(INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(getCurrentFocus().getWindowToken(),0);
        web = new WebView(this); web.setBackgroundColor(BG);
        web.getSettings().setJavaScriptEnabled(true); web.getSettings().setDomStorageEnabled(true);
        web.getSettings().setAllowFileAccess(false); web.getSettings().setAllowContentAccess(false);
        web.getSettings().setMixedContentMode(android.webkit.WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        web.setWebViewClient(new WebViewClient(){
            @Override public void onPageFinished(WebView view, String url) {
                if (view == web) applyWiFiCaptionSize();
            }
            @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return true;
            }
        });
        LinearLayout page = column(0,0);
        page.addView(captionHeader("Wi-Fi 字幕", () -> {
            if (web != null) web.evaluateJavascript("checkConnection()", null);
        }));
        page.addView(web, new LinearLayout.LayoutParams(-1, 0, 1));
        setContentView(page);
        web.loadDataWithBaseURL(origin+"/", html, "text/html", "UTF-8", null);
    }
    private LinearLayout captionHeader(String title, Runnable check) {
        LinearLayout row = new LinearLayout(this);
        row.setGravity(android.view.Gravity.CENTER_VERTICAL);
        row.setPadding(dp(10),dp(3),dp(10),dp(3));
        row.setBackgroundColor(BG);
        TextView heading = text(title,15,INK,true);
        heading.setSingleLine(true);
        heading.setEllipsize(android.text.TextUtils.TruncateAt.END);
        row.addView(heading,new LinearLayout.LayoutParams(0,-2,1));
        addCaptionTool(row,captionSizeButton(),65);
        Button button = action("检查连接");
        button.setOnClickListener(v -> check.run());
        addCaptionTool(row,button,77);
        return row;
    }
    private void addCaptionTool(LinearLayout row,Button button,int width) {
        button.setTextSize(12);
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(width==0?0:dp(width),dp(38),width==0?1:0);
        if(row.getChildCount()>0)params.leftMargin=dp(5);
        row.addView(button,params);
    }
    private Button captionSizeButton() {
        Button button = action("字号 " + captionSize);
        button.setTextSize(12);
        button.setContentDescription("字幕字号，当前 " + captionSize);
        button.setOnClickListener(view -> {
            PopupMenu menu = new PopupMenu(this, button);
            for (int size : CAPTION_SIZES) menu.getMenu().add(1, size, size, size + (size == 24 ? " · 默认" : ""));
            menu.getMenu().setGroupCheckable(1, true, true);
            menu.getMenu().findItem(captionSize).setChecked(true);
            menu.setOnMenuItemClickListener(item -> {
                captionSize = item.getItemId();
                getPreferences(MODE_PRIVATE).edit().putInt("captionSize", captionSize).apply();
                button.setText("字号 " + captionSize);
                button.setContentDescription("字幕字号，当前 " + captionSize);
                if (web != null) applyWiFiCaptionSize();
                else renderBluetooth();
                return true;
            });
            menu.show();
        });
        return button;
    }

    private void applyWiFiCaptionSize() {
        if (web == null) return;
        web.evaluateJavascript("setCaptionSize("+captionSize+")", null);
    }

    private Button action(String value){Button b=new Button(this);b.setText(value);b.setAllCaps(false);b.setTextColor(ACCENT);b.setTextSize(14);b.setMinWidth(0);b.setMinimumWidth(0);b.setPadding(dp(5),0,dp(5),0);b.setBackground(outlined(Color.rgb(248,247,255),11,Color.rgb(229,225,250)));b.setElevation(0);b.setStateListAnimator(null);return b;}
    private void showBluetooth(){
        getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        if(web!=null){web.destroy();web=null;}blePage=false;bleScanPage=true;foundAddresses.clear();
        ScrollView scroll=new ScrollView(this);scroll.setBackgroundColor(BG);
        LinearLayout box=column(20,24);scroll.addView(box);
        identity(box,"蓝牙连接","无需 Wi-Fi，直接连接附近的 Mac");
        Button back=action("‹ 返回连接方式");back.setOnClickListener(v->showPairing());spacedAction(box,back,12);
        addSpace(box,15);
        addSavedComputers(box);
        LinearLayout pairingCard = card(box);
        pairingCard.addView(text("配对新电脑",16,INK,true));
        pairingCard.addView(text("在 Mac 开启蓝牙字幕，输入显示的六位配对码。",12,MUTED,false));
        addSpace(pairingCard,10);
        String savedCode=getPreferences(MODE_PRIVATE).getString("bluetooth_pairing_code","");
        LinearLayout codeRow=new LinearLayout(this);codeRow.setOrientation(LinearLayout.HORIZONTAL);
        bleCode=new EditText(this);bleCode.setHint("六位配对码");bleCode.setContentDescription("电脑上的六位配对码");bleCode.setTextSize(22);bleCode.setSingleLine(true);bleCode.setInputType(android.text.InputType.TYPE_CLASS_NUMBER);bleCode.setFilters(new android.text.InputFilter[]{new android.text.InputFilter.LengthFilter(6)});bleCode.setBackground(rounded(Color.WHITE,12));bleCode.setPadding(dp(16),dp(14),dp(16),dp(14));bleCode.setText(savedCode);
        LinearLayout.LayoutParams codeParams=new LinearLayout.LayoutParams(0,dp(58),1);codeParams.rightMargin=dp(10);codeRow.addView(bleCode,codeParams);
        Button saveCode=action("保存配对码");codeRow.addView(saveCode,new LinearLayout.LayoutParams(dp(108),dp(58)));pairingCard.addView(codeRow,new LinearLayout.LayoutParams(-1,-2));
        addSpace(pairingCard,8);TextView savedHint=text(savedCode.isEmpty()?"仅保存在这台手机，下次进入时自动填入。":"已填入上次保存的配对码。",11,MUTED,false);pairingCard.addView(savedHint);
        saveCode.setOnClickListener(v->{
            String value=bleCode.getText().toString().trim();
            if(!value.matches("[0-9]{6}")){bleCode.setError("请输入六位配对码后再保存");return;}
            getPreferences(MODE_PRIVATE).edit().putString("bluetooth_pairing_code",value).apply();
            savedHint.setText("配对码已保存在本机，下次会自动填入。");
        });

        addSpace(box,12);LinearLayout nearby=card(box);nearby.addView(text("附近的 Mac",16,INK,true));
        bleStatus=text("准备扫描…",12,MUTED,false);nearby.addView(bleStatus);
        bleDevices=column(0,0);nearby.addView(bleDevices);
        Button again=action("重新扫描附近的听桥");again.setOnClickListener(v->startBleScan());spacedAction(nearby,again,9);
        addSpace(box,24);box.addView(text("首次连接可能出现系统蓝牙配对提示，请在两端允许。连接后无需 Wi-Fi。字幕页面保持亮屏；返回本页可以更换电脑。",12,MUTED,false));
        setContentView(scroll);startBleScan();
    }
    private JSONArray savedComputers(){try{return new JSONArray(getPreferences(MODE_PRIVATE).getString("paired_computers","[]"));}catch(Exception e){return new JSONArray();}}
    private JSONObject savedComputer(String address){JSONArray list=savedComputers();for(int i=0;i<list.length();i++){JSONObject p=list.optJSONObject(i);if(p!=null && address.equals(p.optString("address")))return p;}return null;}
    private void rememberComputer(BluetoothDevice device,JSONObject update){
        String id=update.optString("computerID",""),token=update.optString("pairingToken","");if(id.isEmpty() || !token.matches("[A-Za-z0-9_-]{16}"))return;
        try{JSONArray old=savedComputers(),next=new JSONArray();JSONObject peer=new JSONObject();peer.put("id",id);peer.put("token",token);peer.put("address",device.getAddress());peer.put("name",update.optString("computerName","听桥 Mac"));next.put(peer);
            for(int i=0;i<old.length() && next.length()<20;i++){JSONObject p=old.optJSONObject(i);if(p!=null && !id.equals(p.optString("id")) && !device.getAddress().equals(p.optString("address")))next.put(p);}
            getPreferences(MODE_PRIVATE).edit().putString("paired_computers",next.toString()).apply();
        }catch(Exception ignored){}
    }
    private void addSavedComputers(LinearLayout box){
        JSONArray list=savedComputers();if(list.length()==0)return;LinearLayout saved=card(box);saved.addView(text("已配对的电脑",16,INK,true));
        for(int i=0;i<list.length();i++){JSONObject peer=list.optJSONObject(i);if(peer==null)continue;LinearLayout row=new LinearLayout(this);
            Button connect=action(peer.optString("name","听桥 Mac")+" · 连接");LinearLayout.LayoutParams left=new LinearLayout.LayoutParams(0,dp(48),1);left.rightMargin=dp(7);row.addView(connect,left);connect.setOnClickListener(v->{showBluetoothCaptions();ble.connectSaved(peer.optString("address"),peer.optString("token"));});
            Button forget=action("忘记");row.addView(forget,new LinearLayout.LayoutParams(dp(64),dp(48)));forget.setOnClickListener(v->{JSONArray keep=new JSONArray();for(int j=0;j<list.length();j++){JSONObject p=list.optJSONObject(j);if(p!=null && !peer.optString("id").equals(p.optString("id")))keep.put(p);}getPreferences(MODE_PRIVATE).edit().putString("paired_computers",keep.toString()).apply();showBluetooth();});addSpace(saved,8);saved.addView(row);
        }addSpace(box,12);
    }
    private void startBleScan(){
        foundAddresses.clear();if(bleDevices!=null)bleDevices.removeAllViews();
        if(!ble.permitted()){requestPermissions(ble.permissions(),41);return;}
        if(!ble.enabled()){try{startActivityForResult(new Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE),42);}catch(Exception e){bleStatus.setText("请在手机设置中打开蓝牙。");}return;}
        ble.scan();
    }
    @Override public void onRequestPermissionsResult(int request,String[] permissions,int[] grants){
        super.onRequestPermissionsResult(request,permissions,grants);
        if(request==41 && bleScanPage){if(ble.permitted())startBleScan();else bleStatus.setText("蓝牙扫描需要附近设备权限，可在系统设置中允许后重新扫描。");}
    }
    @Override protected void onActivityResult(int request,int result,Intent data){super.onActivityResult(request,result,data);if(updater.onActivityResult(request))return;if(request==43 && result==RESULT_OK && data!=null){String value=data.getStringExtra("pairing");if(value!=null && valid(value)){pairing=value;getPreferences(MODE_PRIVATE).edit().putString("pairing",value).apply();showCaptions(value);}return;}if(request==42 && bleScanPage){if(ble.enabled())startBleScan();else bleStatus.setText("手机蓝牙未开启。");}}
    private void addBleDevice(BluetoothDevice device,String name){
        if(!bleScanPage || !foundAddresses.add(device.getAddress()))return;
        Button connect=action(name+" · 点击连接");connect.setBackground(rounded(Color.WHITE,12));
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-1,dp(58));params.topMargin=dp(12);bleDevices.addView(connect,params);
        connect.setOnClickListener(v->{JSONObject saved=savedComputer(device.getAddress());if(saved!=null){showBluetoothCaptions();ble.connectSaved(device.getAddress(),saved.optString("token"));return;}String code=bleCode.getText().toString().trim();if(!code.matches("[0-9]{6}")){bleCode.setError("请输入电脑显示的六位配对码");return;}showBluetoothCaptions();ble.connect(device,code);});
        bleStatus.setText("已找到听桥，输入配对码后点击连接。");
    }
    private static final class CaptionLayout extends LinearLayout {
        CaptionLayout(android.content.Context context){super(context);setOrientation(VERTICAL);setFocusableInTouchMode(true);setDescendantFocusability(FOCUS_BEFORE_DESCENDANTS);}
        // The subtitle list scrolls itself; focusing a sentence must not pan the whole window.
        @Override public boolean requestChildRectangleOnScreen(View child,android.graphics.Rect rectangle,boolean immediate){return false;}
    }
    private void showBluetoothCaptions(){
        if(getCurrentFocus()!=null)((android.view.inputmethod.InputMethodManager)getSystemService(INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(getCurrentFocus().getWindowToken(),0);
        getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING);
        bleScanPage=false;blePage=true;followBle=true;bleHasMore=false;bleLoadingMore=false;bleCaptionLimit=200;blePrependHeight=-1;bleCaptions.clear();bleCards.clear();bleCardContents.clear();
        LinearLayout page=new CaptionLayout(this);page.setBackgroundColor(BG);
        page.addView(captionHeader("蓝牙字幕", this::checkBluetooth));
        LinearLayout header=column(10,3);header.setBackgroundColor(BG);header.setElevation(dp(1));
        bleStatus=text("正在连接…",11,MUTED,false);
        bleStatus.setIncludeFontPadding(false);
        LinearLayout statusRow=new LinearLayout(this);statusRow.setGravity(android.view.Gravity.CENTER_VERTICAL);
        statusRow.addView(bleStatus,new LinearLayout.LayoutParams(0,-2,1));
        bleShortcutHint=text("",10,MUTED,false);bleShortcutHint.setPadding(dp(4),0,dp(4),0);bleShortcutHint.setVisibility(View.GONE);
        statusRow.addView(bleShortcutHint);
        bleRecordButton=action("开始收音");bleRecordButton.setTextSize(11);
        bleRecordButton.setOnClickListener(v->{
            if(!ble.toggleRecording("toggle"))Toast.makeText(this,"请先等待蓝牙连接完成",Toast.LENGTH_SHORT).show();
        });
        LinearLayout.LayoutParams recParams=new LinearLayout.LayoutParams(dp(74),dp(32));recParams.leftMargin=dp(4);
        statusRow.addView(bleRecordButton,recParams);
        bleTimerBar=new LinearLayout(this);bleTimerBar.setGravity(android.view.Gravity.CENTER_VERTICAL);
        bleTimer=text("",12,ACCENT,true);bleTimer.setPadding(dp(8),dp(4),dp(8),dp(4));bleTimer.setBackground(rounded(Color.rgb(235,234,255),12));bleTimerBar.addView(bleTimer);
        Button extend=action("+延长");extend.setOnClickListener(v->chooseBleExtension());bleTimerBar.addView(extend);bleTimerBar.setVisibility(View.GONE);statusRow.addView(bleTimerBar);header.addView(statusRow);
        bleTimerEnd=null;bleLastServerNow=Double.NaN;
        LinearLayout actions=new LinearLayout(this);
        Button original=action(bleOriginal?"双语":"译文");
        original.setOnClickListener(v->{bleOriginal=!bleOriginal;original.setText(bleOriginal?"双语":"译文");renderBluetooth();});
        Button latest=action("最新 ↓");
        latest.setOnClickListener(v->{followBle=true;bleScroll.post(()->bleScroll.scrollTo(0,Math.max(0,bleRows.getHeight()-bleScroll.getHeight())));});
        Button answer = action("帮我回答"), explain = action("解释刚才"), preset = action("预设提问");
        Button back = action("更换电脑");
        back.setOnClickListener(v -> showBluetooth());
        addCaptionTool(actions,original,0);addCaptionTool(actions,latest,0);
        addCaptionTool(actions,back,0);
        LinearLayout assistantActions=new LinearLayout(this);
        addCaptionTool(assistantActions,answer,0);addCaptionTool(assistantActions,explain,0);addCaptionTool(assistantActions,preset,0);
        addSpace(header,4);header.addView(actions);addSpace(header,4);header.addView(assistantActions);page.addView(header,new LinearLayout.LayoutParams(-1,-2));
        answer.setOnClickListener(v -> askBluetoothAssistant("answer"));
        explain.setOnClickListener(v -> askBluetoothAssistant("explain"));
        preset.setOnClickListener(v -> askBluetoothAssistant("preset"));
        blePresetButton = preset;
        bleScroll=new ScrollView(this);bleScroll.setFillViewport(true);bleScroll.setFocusableInTouchMode(true);bleScroll.setDescendantFocusability(android.view.ViewGroup.FOCUS_BEFORE_DESCENDANTS);bleRows=new LinearLayout(this);bleRows.setOrientation(1);bleRows.setPadding(dp(10),dp(5),dp(10),dp(6));bleScroll.addView(bleRows);
        bleScroll.setOnScrollChangeListener((View v,int x,int y,int oldX,int oldY)->{
            if(bleRows==null)return;
            followBle=bleRows.getHeight()-(y+bleScroll.getHeight())<dp(40);
            if(!followBle && bleHasMore && !bleLoadingMore && y<=dp(40)){
                bleLoadingMore=true;
                blePrependHeight=bleRows.getHeight();
                bleCaptionLimit+=200;
                if(!ble.requestMore(bleCaptionLimit)){bleLoadingMore=false;blePrependHeight=-1;}
            }
        });
        page.addView(bleScroll,new LinearLayout.LayoutParams(-1,0,1));
        FrameLayout overlayHost = new FrameLayout(this);
        overlayHost.addView(page, new FrameLayout.LayoutParams(-1, -1));
        assistantPanel = new AssistantPanel(overlayHost);
        assistantRequestId = "";
        setContentView(overlayHost);renderBluetooth();
    }
    private void checkBluetooth() {
        TextView status = bleStatus;
        status.setText("正在检查蓝牙连接…");
        ble.checkConnection(ok -> {
            if (!blePage || bleStatus != status) return;
            String result=ok?"蓝牙已连接 · 电脑已响应":"未收到电脑回应，请检查蓝牙字幕";
            status.setText(result);
            Toast.makeText(this,result,Toast.LENGTH_SHORT).show();
        });
    }

    private Button blePresetButton;
    private Button bleRecordButton;
    private TextView bleShortcutHint;
    private void askBluetoothAssistant(String action) {
        if (assistantPanel == null || assistantPanel.busy()) return;
        assistantPanel.open(action.equals("answer") ? "帮我回答" : action.equals("explain") ? "解释刚才" : blePresetButton.getText().toString());
        String id = UUID.randomUUID().toString().replace("-", "").substring(0, 12);
        assistantRequestId = id;
        if (!ble.askAssistant(action, id)) {
            assistantPanel.update("请先连接 Mac 的蓝牙字幕。", false);
            return;
        }
        assistantPanel.postDelayed(() -> {
            if (assistantPanel != null && id.equals(assistantRequestId) && assistantPanel.busy()) {
                assistantPanel.update("暂未收到回复，请检查 Mac 连接。", false);
            }
        }, 60000);
    }
    private void applyBluetoothUpdate(JSONObject update){
        if(!blePage)return;
        try{
            boolean live=update.optBoolean("running");
            bleTimerEnd=live && !update.isNull("timerEndAt") ? update.optDouble("timerEndAt") : null;
            if(!update.isNull("serverNow") && update.optDouble("serverNow")!=bleLastServerNow){bleLastServerNow=update.optDouble("serverNow");bleClockOffset=(long)(bleLastServerNow*1000)-System.currentTimeMillis();}
            drawBleTimer();
            if(bleRecordButton!=null){
                bleRecordButton.setText(live?"结束收音":"开始收音");
                bleRecordButton.setTextColor(live?Color.WHITE:ACCENT);
                bleRecordButton.setBackground(live?rounded(INK,11):outlined(Color.rgb(248,247,255),11,Color.rgb(229,225,250)));
            }
            if(bleShortcutHint!=null){
                String shortcut=update.optString("toggleShortcut","").trim();
                bleShortcutHint.setText(shortcut);
                bleShortcutHint.setVisibility(shortcut.isEmpty()?View.GONE:View.VISIBLE);
            }
            String kind=update.getString("kind");if("snapshot".equals(kind)){bleCaptions.clear();bleCaptionLimit=Math.max(200,update.getJSONArray("captions").length());}else if(!"patch".equals(kind))throw new JSONException("invalid update");
            if(update.has("presetTitle") && blePresetButton != null){String title=update.optString("presetTitle", "").trim();blePresetButton.setText(title.isEmpty()?"预设提问":title);}
            if(update.has("hasMore"))bleHasMore=update.optBoolean("hasMore",false);
            JSONArray removed=update.optJSONArray("removed");if(removed!=null)for(int i=0;i<removed.length();i++)bleCaptions.remove(removed.getString(i));
            JSONArray captions=update.getJSONArray("captions");for(int i=0;i<captions.length();i++){JSONObject c=captions.getJSONObject(i);bleCaptions.put(c.getString("id"),c);}
            int cap=Math.max(200,bleCaptionLimit);
            if(bleCaptions.size()>cap){ArrayList<JSONObject> ordered=orderedCaptions();while(ordered.size()>cap)bleCaptions.remove(ordered.remove(0).getString("id"));}
            bleLoadingMore=false;
            bleStatus.setText("蓝牙已连接 · "+update.optString("status","等待字幕"));
            if ("snapshot".equals(kind) || captions.length() > 0 || (removed != null && removed.length() > 0)) renderBluetooth();
            JSONObject assistant = update.optJSONObject("assistant");
            if (assistant != null && assistantPanel != null && assistantRequestId.equals(assistant.optString("id"))) {
                assistantPanel.updateReasoning(assistant.optString("reasoning", ""));
                assistantPanel.update(assistant.optString("text"), "waiting".equals(assistant.optString("state")));
            }
        }catch(JSONException error){bleStatus.setText("收到的字幕格式不完整，正在等待补齐。");}
    }
    private ArrayList<JSONObject> orderedCaptions(){ArrayList<JSONObject> list=new ArrayList<>(bleCaptions.values());Collections.sort(list,(a,b)->Double.compare(a.optDouble("date"),b.optDouble("date")));return list;}
    private void renderBluetooth(){
        if(!blePage || bleRows==null)return;
        boolean follow=followBle;int previousY=bleScroll.getScrollY();
        for(String id:new ArrayList<>(bleCards.keySet())){
            if(!bleCaptions.containsKey(id)){bleRows.removeView(bleCards.remove(id));bleCardContents.remove(id);}
        }
        if(bleCards.isEmpty())bleRows.removeAllViews();
        int index=0;
        for(JSONObject c:orderedCaptions()){
            String id=c.optString("id"), contents=captionSize+":"+bleOriginal+":"+c;
            View row=bleCards.get(id);
            if(!contents.equals(bleCardContents.get(id))){
                if(row!=null)bleRows.removeView(row);
                row=captionCard(c);bleCards.put(id,row);bleCardContents.put(id,contents);
            }else if(bleRows.indexOfChild(row)!=index)bleRows.removeView(row);
            if(row.getParent()==null)bleRows.addView(row,index);
            index++;
        }
        if(bleCaptions.isEmpty()){bleCaptionLimit=200;TextView empty=text("等待下一句对话…",18,MUTED,false);empty.setPadding(dp(16),dp(70),dp(16),dp(70));bleRows.addView(empty);}
        final int oldHeight=blePrependHeight;
        blePrependHeight=-1;
        bleScroll.post(()->{
            if(follow){bleScroll.scrollTo(0,Math.max(0,bleRows.getHeight()-bleScroll.getHeight()));}
            else if(oldHeight>0 && bleRows.getHeight()>oldHeight){bleScroll.scrollTo(0,previousY+(bleRows.getHeight()-oldHeight));}
            else{bleScroll.scrollTo(0,previousY);}
            followBle=follow;
        });
    }
    private View captionCard(JSONObject caption){
        LinearLayout row=column(10,5);row.setBackground(rounded(Color.WHITE,10));
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-1,-2);
        params.bottomMargin=dp(4);row.setLayoutParams(params);
        Date date=new Date((long)((caption.optDouble("date")+978307200)*1000));
        addCaptionLine(row,android.text.format.DateFormat.format("HH:mm:ss",date).toString(),10,MUTED,false);
        String original=caption.optString("original"),translated=caption.optString("translated");
        boolean draft=caption.optBoolean("isDraft");
        if((bleOriginal || draft) && !original.isEmpty())addCaptionLine(row,original,Math.max(11,Math.round(captionSize*.58f)),MUTED,false);
        addCaptionLine(row,!translated.isEmpty()?translated:draft?"正在听 · 确认整句后翻译":"正在翻译…",captionSize,INK,!draft);
        return row;
    }
    private void addCaptionLine(LinearLayout row,String value,int size,int color,boolean selectable){
        TextView line=text(value,size,color,false);
        line.setIncludeFontPadding(false);
        line.setTextIsSelectable(selectable);
        LinearLayout.LayoutParams params=new LinearLayout.LayoutParams(-1,-2);
        if(row.getChildCount()>0)params.topMargin=dp(2);
        row.addView(line,params);
    }
    @Override public void onBackPressed(){ if(web!=null || blePage || bleScanPage)showPairing();else super.onBackPressed(); }
    @Override protected void onPause(){super.onPause();if(web!=null)web.onPause();}
    @Override protected void onResume(){super.onResume();if(web!=null)web.onResume();if(ble!=null && blePage)ble.resume();updater.onResume();}
    @Override protected void onSaveInstanceState(Bundle state){super.onSaveInstanceState(state);updater.save(state);}
    @Override protected void onDestroy(){timerHandler.removeCallbacksAndMessages(null);updater.destroy();if(web!=null)web.destroy();if(ble!=null)ble.destroy();super.onDestroy();}
}
