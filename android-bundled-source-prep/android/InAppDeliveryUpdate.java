package com.bigbrother.online;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.webkit.WebView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;
import androidx.core.content.FileProvider;
import androidx.webkit.*;
import org.json.JSONObject;
import java.io.*;
import java.net.URL;
import javax.net.ssl.HttpsURLConnection;
import java.security.MessageDigest;
import java.util.Collections;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;

/** Native truck, verified private APK download, and explicit Android installer handoff. */
final class BundledUpdate {
    private static final String SIGNER_SHA256="c27ddbafc45c108113e3401b64a603dd1f792fbfada8c53a355465c42643ce7c";
    private final Activity a;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private AlertDialog dialog;
    private TextView detail,note;
    private ProgressBar bar;
    private JavaScriptReplyProxy reply;
    private boolean foreground,busy,reopenAfterSettings,installerLaunched;
    private volatile boolean dead;
    private long lastCheck=-900000L,promptedVersion=-1,promptedReady=-1;
    private int percent=-1;
    private String version="Installed version",status="Ready to check for updates.";
    private InAppUpdateCatalog offer;
    private File ready;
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
    void resume(){
        foreground=true;
        if(reopenAfterSettings){reopenAfterSettings=false;open();}
        else maybePrompt();
    }
    void pause(){foreground=false;if(dialog!=null)dialog.dismiss();}
    void destroy(){
        dead=true;pause();reply=null;ui.removeCallbacksAndMessages(null);worker.shutdownNow();
        if(ready!=null&&!installerLaunched)ready.delete();
    }
    private boolean canShow(){return !dead&&foreground&&!a.isFinishing()&&!a.isDestroyed();}
    private long installedVersion()throws Exception{
        PackageInfo p=a.getPackageManager().getPackageInfo(a.getPackageName(),0);
        return Build.VERSION.SDK_INT>=28?p.getLongVersionCode():p.versionCode;
    }
    private String fullStatus(){return version+" · "+status;}
    private boolean installAllowed(){return Build.VERSION.SDK_INT<26||a.getPackageManager().canRequestPackageInstalls();}
    private String button(){
        if(busy)return "Please wait";
        if(ready!=null)return installAllowed()?"Install Update":"Allow installation";
        return offer==null?"Check for updates":"Download & Update";
    }
    private void send(){
        if(reply!=null)try{
            JSONObject o=new JSONObject();o.put("version",version);o.put("status",fullStatus());o.put("busy",busy);reply.postMessage(o.toString());
        }catch(Exception ex){reply=null;}
        if(dialog!=null&&dialog.isShowing()){
            detail.setText(fullStatus());
            bar.setVisibility(busy?View.VISIBLE:View.GONE);
            bar.setIndeterminate(percent<0);
            if(percent>=0)bar.setProgress(percent);
            note.setText(ready!=null?
                (installAllowed()?"Update verified. Save your unfinished work before installing. Android will ask for approval.":
                "Android requires permission to install updates from this app. Installation remains subject to Android and Play Protect checks."):
                (busy?"You can close this window and continue working.":"Download the update inside BIG BROTHER. Installation requires your approval."));
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setText(button());
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).setEnabled(!busy);
        }
    }
    private int dp(int n){return Math.round(n*a.getResources().getDisplayMetrics().density);}
    private TextView text(String s,int size,int color,boolean bold){
        TextView t=new TextView(a);t.setText(s);t.setTextSize(size);t.setTextColor(color);t.setGravity(Gravity.CENTER);
        if(bold)t.setTypeface(android.graphics.Typeface.DEFAULT_BOLD);return t;
    }
    private void open(){
        if(!canShow()||dialog!=null)return;
        LinearLayout content=new LinearLayout(a);content.setOrientation(LinearLayout.VERTICAL);
        content.setGravity(Gravity.CENTER_HORIZONTAL);content.setPadding(dp(22),dp(12),dp(22),dp(10));
        content.addView(text("BIG BROTHER",24,0xff173b70,true));
        content.addView(text("M O B I L E",13,0xff52718e,true));
        content.addView(new UpdateTruckView(a),new LinearLayout.LayoutParams(-1,dp(155)));
        detail=text(fullStatus(),16,0xff173b70,true);content.addView(detail);
        bar=new ProgressBar(a,null,android.R.attr.progressBarStyleHorizontal);bar.setMax(100);
        LinearLayout.LayoutParams progressParams=new LinearLayout.LayoutParams(-1,dp(6));
        progressParams.topMargin=dp(16);progressParams.bottomMargin=dp(6);content.addView(bar,progressParams);
        note=text("",13,0xff52718e,false);note.setPadding(0,dp(10),0,0);content.addView(note);
        AlertDialog own=new AlertDialog.Builder(a).setView(content)
            .setNegativeButton("Later",null).setPositiveButton(button(),null).create();
        dialog=own;
        own.setOnDismissListener(d->{if(dialog==own){dialog=null;detail=null;note=null;bar=null;}});
        own.setOnShowListener(d->{own.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v->{
            if(dialog==own&&canShow()&&!busy)onAction();
        });send();});own.show();
    }
    private void maybePrompt(){
        if(!canShow()||busy||offer==null)return;
        if(ready!=null){
            if(promptedReady==offer.version)return;
            promptedReady=offer.version;
        }else{
            if(promptedVersion==offer.version)return;
            promptedVersion=offer.version;
        }
        if(dialog==null)open();else send();
    }
    private void onAction(){
        if(ready!=null)install();
        else if(offer!=null)downloadNow();
        else checkNow();
    }
    void check(){if(offer==null&&SystemClock.elapsedRealtime()-lastCheck>=900000L)checkNow();}
    private void checkNow(){
        if(!canShow()||busy||ready!=null)return;
        lastCheck=SystemClock.elapsedRealtime();busy=true;offer=null;percent=-1;status="Checking for updates…";send();
        worker.execute(()->{
            InAppUpdateCatalog found=null;String result;
            try{
                if(!InAppUpdateCatalog.PACKAGE.equals(a.getPackageName()))throw new IOException("Unexpected package");
                found=readOffer(installedVersion());
                result=found==null?"You're up to date.":"V3.0."+(found.version-30000)+" is available.";
            }catch(Exception e){result="Update check unavailable. Retry when connected.";}
            final InAppUpdateCatalog next=found;final String message=result;
            ui.post(()->{if(dead)return;busy=false;offer=next;status=message;send();maybePrompt();});
        });
    }
    private static HttpsURLConnection connect(URL url)throws IOException{
        if(!InAppUpdateCatalog.allowedCatalogOrigin(url))throw new IOException("Invalid update origin");
        HttpsURLConnection c=(HttpsURLConnection)url.openConnection();
        c.setInstanceFollowRedirects(false);c.setConnectTimeout(10000);c.setReadTimeout(20000);c.setUseCaches(false);
        c.setRequestProperty("User-Agent","BIG-BROTHER-Bundled-Android");return c;
    }
    private static boolean redirect(int code){return code==301||code==302||code==303||code==307||code==308;}
    private static URL redirectTo(HttpsURLConnection c,URL from)throws Exception{
        String location=c.getHeaderField("Location");if(location==null)throw new IOException("Missing redirect");
        URL next=new URL(from,location);if(!InAppUpdateCatalog.allowedCatalogOrigin(next))throw new IOException("Invalid update redirect");
        return next;
    }
    private InAppUpdateCatalog readOffer(long installed)throws Exception{
        URL url=new URL(InAppUpdateCatalog.BASE+"bb-mobile-update.json?t="+(System.currentTimeMillis()/60000L));
        for(int redirects=0;redirects<=5;redirects++){
            HttpsURLConnection c=connect(url);c.setRequestProperty("Accept","application/json");
            try{
                int code=c.getResponseCode();
                if(redirect(code)){url=redirectTo(c,url);continue;}
                if(code!=200)throw new IOException("Catalog unavailable");
                JSONObject m;
                try(InputStream in=c.getInputStream();ByteArrayOutputStream out=new ByteArrayOutputStream()){
                    byte[] buffer=new byte[4096];int count;
                    while((count=in.read(buffer))!=-1){if(out.size()+count>32768)throw new IOException("Catalog too large");out.write(buffer,0,count);}
                    m=new JSONObject(out.toString("UTF-8"));
                }
                return InAppUpdateCatalog.validate(m.optInt("schema"),m.optString("channel"),m.optString("package"),
                    m.optLong("versionCode",-1),m.optString("name"),m.optLong("size",-1),m.optString("sha256"),m.optString("url"),installed);
            }finally{c.disconnect();}
        }
        throw new IOException("Too many redirects");
    }
    private void progress(String text,int value){
        ui.post(()->{if(dead||!busy)return;status=text;percent=value;send();});
    }
    private void downloadNow(){
        if(!canShow()||busy||offer==null||ready!=null)return;
        final InAppUpdateCatalog selected=offer;
        busy=true;percent=0;status="Downloading your update… 0%";send();
        worker.execute(()->{
            File file=null;
            try{file=download(selected);}catch(Exception ignored){}
            final File verified=file;
            if(dead){if(verified!=null)verified.delete();return;}
            ui.post(()->{
                if(dead){if(verified!=null)verified.delete();return;}
                busy=false;percent=-1;ready=verified;
                status=verified==null?"Download or verification failed. Retry update.":"Update downloaded and verified.";
                send();maybePrompt();
            });
        });
    }
    private File download(InAppUpdateCatalog selected)throws Exception{
        File folder=new File(a.getCacheDir(),"apk_updates");
        if(!folder.isDirectory()&&!folder.mkdirs())throw new IOException("Update storage unavailable");
        if(!folder.getCanonicalFile().getParentFile().equals(a.getCacheDir().getCanonicalFile()))throw new IOException("Invalid update storage");
        File[] old=folder.listFiles();if(old!=null)for(File item:old)
            if(item.getName().startsWith("bb-update-")&&System.currentTimeMillis()-item.lastModified()>86400000L)item.delete();
        File apk=File.createTempFile("bb-update-",".apk",folder);boolean ok=false;
        try{
            URL url=new URL(selected.url);
            for(int redirects=0;redirects<=5;redirects++){
                HttpsURLConnection c=connect(url);c.setRequestProperty("Accept","application/vnd.android.package-archive, application/octet-stream");
                try{
                    int code=c.getResponseCode();
                    if(redirect(code)){url=redirectTo(c,url);continue;}
                    if(code!=200||(c.getContentLengthLong()>=0&&c.getContentLengthLong()!=selected.size))throw new IOException("Download unavailable or size mismatch");
                    try(InputStream in=c.getInputStream();FileOutputStream out=new FileOutputStream(apk)){
                        VerifiedUpdatePayload.copy(in,out,selected.size,selected.sha256,p->progress("Downloading your update… "+p+"%",p));
                        out.getFD().sync();
                    }
                    progress("Checking APK integrity and signing certificate…",-1);
                    verifyIdentity(apk,selected);ok=true;return apk;
                }finally{c.disconnect();}
            }
            throw new IOException("Too many redirects");
        }finally{if(!ok)apk.delete();}
    }
    private static Set<String> signers(PackageInfo p)throws Exception{
        Signature[] signatures=Build.VERSION.SDK_INT>=28?(p.signingInfo==null?null:p.signingInfo.getApkContentsSigners()):p.signatures;
        if(signatures==null||signatures.length==0)throw new IOException("Signing certificate unavailable");
        Set<String> result=new HashSet<>();
        for(Signature s:signatures)result.add(VerifiedUpdatePayload.hex(MessageDigest.getInstance("SHA-256").digest(s.toByteArray())));
        return result;
    }
    private void verifyIdentity(File file,InAppUpdateCatalog selected)throws Exception{
        PackageManager pm=a.getPackageManager();int flags=Build.VERSION.SDK_INT>=28?PackageManager.GET_SIGNING_CERTIFICATES:PackageManager.GET_SIGNATURES;
        PackageInfo installed=pm.getPackageInfo(a.getPackageName(),flags),next=pm.getPackageArchiveInfo(file.getAbsolutePath(),flags);
        if(next==null||!InAppUpdateCatalog.PACKAGE.equals(next.packageName)||!InAppUpdateCatalog.PACKAGE.equals(installed.packageName))
            throw new IOException("Wrong APK package");
        long v=Build.VERSION.SDK_INT>=28?next.getLongVersionCode():next.versionCode;
        Set<String> pin=Collections.singleton(SIGNER_SHA256);
        if(v!=selected.version||v<=installedVersion()||!pin.equals(signers(installed))||!pin.equals(signers(next)))
            throw new IOException("APK version or signing certificate mismatch");
    }
    private void install(){
        if(!canShow()||busy||ready==null||offer==null)return;
        if(!installAllowed()){
            // Explicit native button only. Never launch an installer after returning from settings automatically.
            try{
                reopenAfterSettings=true;
                a.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+a.getPackageName())));
            }catch(Exception e){reopenAfterSettings=false;Toast.makeText(a,"Android installation settings unavailable.",Toast.LENGTH_LONG).show();}
            return;
        }
        final File file=ready;final InAppUpdateCatalog selected=offer;
        busy=true;percent=-1;status="Rechecking update integrity…";send();
        worker.execute(()->{
            boolean valid=false;
            try{VerifiedUpdatePayload.verify(file,selected);verifyIdentity(file,selected);valid=true;}catch(Exception ignored){}
            final boolean verified=valid;
            ui.post(()->{
                if(dead)return;
                busy=false;percent=-1;
                if(!verified){file.delete();ready=null;status="Update verification failed. Download again.";send();return;}
                status="Update verified. Ready to install.";send();
                // No launch from background, after closing the dialog, or after a permission revocation.
                if(!canShow()||dialog==null||!dialog.isShowing()||ready!=file||offer!=selected||!installAllowed())return;
                try{
                    Uri uri=FileProvider.getUriForFile(a,a.getPackageName()+".camera.fileprovider",file);
                    Intent intent=new Intent(Intent.ACTION_INSTALL_PACKAGE);
                    intent.setData(uri);intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                    intent.setClipData(ClipData.newRawUri("Verified BIG BROTHER APK",uri));
                    a.startActivity(intent);installerLaunched=true;
                    if(dialog!=null)dialog.dismiss();
                }catch(Exception e){Toast.makeText(a,"Android installer unavailable.",Toast.LENGTH_LONG).show();}
            });
        });
    }
}
