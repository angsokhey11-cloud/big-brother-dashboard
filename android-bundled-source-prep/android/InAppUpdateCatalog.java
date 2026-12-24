package com.bigbrother.online;

import java.net.URL;
import java.util.Arrays;

/** Strict catalog identity and URL policy, independent of Android UI. */
final class InAppUpdateCatalog {
    static final String PACKAGE="com.bigbrother.online.bundleddev";
    static final String CHANNEL="bundled-online-dev";
    static final String BASE="https://github.com/angsokhey11-cloud/big-brother-dashboard/releases/download/"+CHANNEL+"/";
    static final long LIMIT=200L*1024*1024;
    final long version;
    final String url;
    final long size;
    final String sha256;
    private InAppUpdateCatalog(long version, String url,long size,String sha256){this.version=version;this.url=url;this.size=size;this.sha256=sha256.toLowerCase(java.util.Locale.ROOT); }

    static InAppUpdateCatalog validate(int schema,String channel,String pkg,long version,String name,long size,String sha,String url,long installed){
        if(schema!=1||!CHANNEL.equals(channel)||!PACKAGE.equals(pkg)||version<30000||version>Integer.MAX_VALUE
                ||size<=0||size>LIMIT||sha==null||!sha.matches("[0-9a-fA-F]{64}"))
            throw new IllegalArgumentException("Invalid update catalog");
        String expected="BIG-BROTHER-Online-Bundled-DEV-"+version+".apk";
        if(!expected.equals(name)||!(BASE+expected).equals(url))
            throw new IllegalArgumentException("Unexpected update destination");
        return version>installed?new InAppUpdateCatalog(version,BASE+expected,size,sha):null;
    }
    static boolean allowedCatalogOrigin(URL u){
        return "https".equals(u.getProtocol())&&u.getUserInfo()==null&&u.getRef()==null
            &&(u.getPort()==-1||u.getPort()==443)
            &&Arrays.asList("github.com","release-assets.githubusercontent.com","objects.githubusercontent.com").contains(u.getHost());
    }
}
