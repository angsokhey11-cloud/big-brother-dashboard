package com.bigbrother.online;

import android.app.Activity;
import android.app.AlertDialog;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.content.pm.PackageInfo;
import android.webkit.WebView;
import androidx.webkit.*;
import org.json.JSONObject;
import java.io.*;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;
import java.util.Collections;
import java.util.Arrays;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;

/** Read-only version information. Installation is outside the app, via the company's managed distribution. */
final class BundledUpdate {
    private static final String REPO="angsokhey11-cloud/big-brother-dashboard", TAG="bundled-online-dev";
    private final Activity a;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private AlertDialog dialog;
    private JavaScriptReplyProxy reply;
    private boolean foreground,dead,busy;
    private long lastCheck=-60000;
    private String version="Installed version",status="Contact your company administrator for approved updates.";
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
    void resume(){foreground=true;}
    void pause(){foreground=false;if(dialog!=null)dialog.dismiss();}
    void destroy(){dead=true;pause();reply=null;ui.removeCallbacksAndMessages(null);worker.shutdownNow();}
    private void send(){
        if(reply!=null)try{JSONObject o=new JSONObject();o.put("version",version);o.put("status",status);o.put("busy",busy);reply.postMessage(o.toString());}catch(Exception ex){reply=null;}
        if(dialog!=null&&dialog.isShowing()){
            dialog.setMessage(version+"\n\n"+status+"\n\nInstallation is managed by your company administrator.");
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(!busy);
        }
    }
    private void open(){
        if(dead||!foreground||a.isFinishing()||a.isDestroyed()||dialog!=null)return;
        dialog=new AlertDialog.Builder(a).setTitle("Application update").setMessage(status)
            .setNegativeButton("Close",null).setPositiveButton("Check",null).create();
        dialog.setOnDismissListener(d->dialog=null);
        dialog.setOnShowListener(d->{dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->checkNow());send();});
        dialog.show();
    }
    void check(){if(SystemClock.elapsedRealtime()-lastCheck>=60000)checkNow();}
    private void checkNow(){
        if(dead||busy||!foreground)return;
        lastCheck=SystemClock.elapsedRealtime();busy=true;status="Checking published version information…";send();
        worker.execute(()->{
            String result;
            try{
                PackageInfo p=a.getPackageManager().getPackageInfo(a.getPackageName(),0);
                long installed=Build.VERSION.SDK_INT>=28?p.getLongVersionCode():p.versionCode;
                long found=readVersion();
                result=found>installed?"A newer catalog version exists. Contact your company administrator for an approved update.":"No newer version in the current catalog.";
            }catch(Exception e){result="Version check unavailable. Contact your company administrator.";}
            final String message=result;
            ui.post(()->{if(dead)return;busy=false;status=message;send();});
        });
    }
    private long readVersion()throws Exception{
        URL url=new URL("https://github.com/"+REPO+"/releases/download/"+TAG+"/bb-mobile-update.json");
        for(int redirects=0;redirects<=5;redirects++){
            if(!"https".equals(url.getProtocol())||url.getUserInfo()!=null||(url.getPort()!=-1&&url.getPort()!=443)||
                 !Arrays.asList("github.com","release-assets.githubusercontent.com","objects.githubusercontent.com").contains(url.getHost()))throw new IOException("Invalid catalog origin");
            HttpsURLConnection c=(HttpsURLConnection)url.openConnection();
            c.setInstanceFollowRedirects(false);c.setConnectTimeout(10000);c.setReadTimeout(15000);c.setUseCaches(false);
            c.setRequestProperty("Accept","application/json");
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
                if(m.optInt("schema")!=1||!TAG.equals(m.optString("channel"))||!a.getPackageName().equals(m.optString("package")))throw new IOException("Catalog identity mismatch");
                long v=m.optLong("versionCode",-1);if(v<30000||v>Integer.MAX_VALUE)throw new IOException("Invalid version");return v;
            }finally{c.disconnect();}
        }
        throw new IOException("Too many redirects");
    }
}
