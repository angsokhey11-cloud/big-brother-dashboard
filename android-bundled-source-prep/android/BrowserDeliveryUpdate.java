package com.bigbrother.online;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.webkit.WebView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;
import androidx.webkit.*;
import org.json.JSONObject;
import java.io.*;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;
import java.util.Collections;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;

/** Approved browser delivery: no package-install permission, APK handling, or automatic browser launch. */
final class BundledUpdate {
    private final Activity a;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private AlertDialog dialog;
    private TextView detail;
    private JavaScriptReplyProxy reply;
    private boolean foreground,dead,busy;
    private long lastCheck=-900000L,promptedVersion=-1;
    private String version="Installed version",status="Ready to check for updates.";
    private UpdateCatalog offer;
    BundledUpdate(Activity activity){
        a=activity;
        try{version="V"+a.getPackageManager().getPackageInfo(a.getPackageName(),0).versionName.replace("-bundled-dev","");}catch(Exception ignored){}
    }
    void attach(WebView browser){
        if(!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER))return;
        WebViewCompat.addWebMessageListener(browser,"BBNativeAppUpdate",Collections.singleton("https://app.bigbrother.test"),(view,message,origin,main,r)->{
            if(!main||!"https://app.bigbrother.test".equals(origin.toString()))return;
            Uri page=Uri.parse(view.getUrl()==null?"":view.getUrl());
            if(!"https".equals(page.getScheme())||!"app.bigbrother.test".equals(page.getHost())||
               (page.getPort()!=-1&&page.getPort()!=443)||!"/big-brother-dashboard/mobile.html".equals(page.getPath()))return;
            if(message.getType()!=WebMessageCompat.TYPE_STRING)return;
            String cmd=message.getData();
            if(!"status".equals(cmd)&&!"open".equals(cmd))return;
            ui.post(()->{if(dead)return;reply=r;send();if("open".equals(cmd))open();});
        });
    }
    void resume(){foreground=true;maybePrompt();}
    void pause(){foreground=false;if(dialog!=null)dialog.dismiss();}
    void destroy(){dead=true;pause();reply=null;ui.removeCallbacksAndMessages(null);worker.shutdownNow();}
    private boolean canShow(){return !dead&&foreground&&!a.isFinishing()&&!a.isDestroyed();}
    private String fullStatus(){return version+" · "+status;}
    private void send(){
        if(reply!=null)try{JSONObject o=new JSONObject();o.put("version",version);o.put("status",fullStatus());o.put("busy",busy);reply.postMessage(o.toString());}catch(Exception ex){reply=null;}
        if(dialog!=null&&dialog.isShowing()){
            detail.setText(fullStatus());
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setText(offer==null?"Check for updates":"Download update");
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(!busy);
        }
    }
    private int dp(int n){return Math.round(n*a.getResources().getDisplayMetrics().density);}
    private void open(){
        if(!canShow()||dialog!=null)return;
        LinearLayout content=new LinearLayout(a);content.setOrientation(LinearLayout.VERTICAL);
        content.setGravity(Gravity.CENTER_HORIZONTAL);content.setPadding(dp(22),dp(12),dp(22),dp(10));
        content.addView(new UpdateTruckView(a),new LinearLayout.LayoutParams(-1,dp(150)));
        detail=new TextView(a);detail.setGravity(Gravity.CENTER);detail.setTextSize(16);detail.setText(fullStatus());
        content.addView(detail);
        TextView note=new TextView(a);note.setGravity(Gravity.CENTER);note.setTextSize(13);note.setPadding(0,dp(10),0,0);
        note.setText("Updates download in your browser. Save your work, then use Android's normal installation approval.");
        content.addView(note);
        AlertDialog own=new AlertDialog.Builder(a).setTitle("BIG BROTHER Mobile update").setView(content)
            .setNegativeButton("Later",null).setPositiveButton("Check for updates",null).create();
        dialog=own;
        own.setOnDismissListener(d->{if(dialog==own){dialog=null;detail=null;}});
        own.setOnShowListener(d->{own.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            if(dialog==own&&!busy){if(offer!=null)openBrowser(offer);else checkNow();}
        });send();});
        own.show();
    }
    private void maybePrompt(){
        if(!canShow()||busy||offer==null||promptedVersion==offer.version)return;
        promptedVersion=offer.version;
        if(dialog==null)open();
    }
    private void openBrowser(UpdateCatalog selected){
        if(!canShow()||busy||selected!=offer)return;
        try{
            // Only a direct tap on native dialog can reach this method.
            // URL is constructed by the catalog policy, not accepted from web content.
            Intent intent=new Intent(Intent.ACTION_VIEW,Uri.parse(selected.url));
            intent.addCategory(Intent.CATEGORY_BROWSABLE);
            a.startActivity(intent);
            if(dialog!=null)dialog.dismiss();
        }catch(Exception e){Toast.makeText(a,"No browser available to open the update.",Toast.LENGTH_LONG).show();}
    }
    void check(){if(SystemClock.elapsedRealtime()-lastCheck>=900000L)checkNow();}
    private void checkNow(){
        if(!canShow()||busy)return;
        lastCheck=SystemClock.elapsedRealtime();busy=true;offer=null;status="Checking for updates…";send();
        worker.execute(()->{
            UpdateCatalog found=null;String result;
            try{
                PackageInfo p=a.getPackageManager().getPackageInfo(a.getPackageName(),0);
                long installed=Build.VERSION.SDK_INT>=28?p.getLongVersionCode():p.versionCode;
                if(!UpdateCatalog.PACKAGE.equals(a.getPackageName()))throw new IOException("Unexpected package");
                found=readOffer(installed);
                result=found==null?"You're up to date.":"V3.0."+(found.version-30000)+" is available.";
            }catch(Exception e){result="Update check unavailable. Retry when connected.";}
            final UpdateCatalog next=found;final String message=result;
            ui.post(()->{if(dead)return;busy=false;offer=next;status=message;send();maybePrompt();});
        });
    }
    private UpdateCatalog readOffer(long installed)throws Exception{
        URL url=new URL(UpdateCatalog.BASE+"bb-mobile-update.json?t="+(System.currentTimeMillis()/60000L));
        for(int redirects=0;redirects<=5;redirects++){
            if(!UpdateCatalog.allowedCatalogOrigin(url))throw new IOException("Invalid catalog origin");
            HttpsURLConnection c=(HttpsURLConnection)url.openConnection();
            c.setInstanceFollowRedirects(false);c.setConnectTimeout(10000);c.setReadTimeout(15000);c.setUseCaches(false);
            c.setRequestProperty("Accept","application/json");c.setRequestProperty("User-Agent","BIG-BROTHER-Bundled-Android");
            try{
                int code=c.getResponseCode();
                if(code==301||code==302||code==303||code==307||code==308){
                    String location=c.getHeaderField("Location");if(location==null)throw new IOException("Missing redirect");url=new URL(url,location);continue;
                }
                if(code!=200)throw new IOException("Catalog unavailable");
                JSONObject m;
                try(InputStream in=c.getInputStream();ByteArrayOutputStream out=new ByteArrayOutputStream()){
                    byte[] buffer=new byte[4096];int count;while((count=in.read(buffer))!=-1){if(out.size()+count>32768)throw new IOException("Catalog too large");out.write(buffer,0,count);}m=new JSONObject(out.toString("UTF-8"));
                }
                return UpdateCatalog.validate(m.optInt("schema"),m.optString("channel"),m.optString("package"),m.optLong("versionCode",-1),m.optString("name"),m.optLong("size",-1),m.optString("sha256"),m.optString("url"),installed);
            }finally{c.disconnect();}
        }
        throw new IOException("Too many redirects");
    }
}
