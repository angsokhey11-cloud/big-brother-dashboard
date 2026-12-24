package com.bigbrother.online;
import java.net.URL;
public final class TestInAppUpdateCatalog {
    static final String SHA="a".repeat(64);
    static final String NAME="BIG-BROTHER-Online-Bundled-DEV-30069.apk", URL=InAppUpdateCatalog.BASE+NAME;
    static void require(boolean v){if(!v)throw new AssertionError();}
    static void invalid(Runnable r){try{r.run();throw new AssertionError("Invalid catalog accepted");}catch(IllegalArgumentException expected){}}
    static InAppUpdateCatalog check(String channel,String pkg,long v,String name,long size,String sha,String url,long installed){
        return InAppUpdateCatalog.validate(1,channel,pkg,v,name,size,sha,url,installed);
    }
    public static void main(String[] args)throws Exception{
        String c=InAppUpdateCatalog.CHANNEL,p=InAppUpdateCatalog.PACKAGE;
        InAppUpdateCatalog next=check(c,p,30069,NAME,100,SHA,URL,30068);
        require(next!=null&&next.version==30069&&next.url.equals(URL)&&next.size==100&&next.sha256.equals(SHA));
        require(check(c,p,30069,NAME,100,SHA,URL,30069)==null);
        require(check(c,p,30069,NAME,100,SHA,URL,30070)==null);
        invalid(()->check("stable",p,30069,NAME,100,SHA,URL,30068));
        invalid(()->check(c,"com.other",30069,NAME,100,SHA,URL,30068));
        invalid(()->check(c,p,30070,NAME,100,SHA,URL,30068));
        invalid(()->check(c,p,30069,NAME,0,SHA,URL,30068));
        invalid(()->check(c,p,30069,NAME,InAppUpdateCatalog.LIMIT+1,SHA,URL,30068));
        invalid(()->check(c,p,30069,NAME,100,"bad",URL,30068));
        invalid(()->check(c,p,30069,NAME,100,SHA,URL+"?x=evil",30068));
        invalid(()->check(c,p,30069,NAME,100,SHA,"https://evil.example/"+NAME,30068));
        invalid(()->InAppUpdateCatalog.validate(2,c,p,30069,NAME,100,SHA,URL,30068));
        require(InAppUpdateCatalog.allowedCatalogOrigin(new URL("https://github.com/x")));
        require(InAppUpdateCatalog.allowedCatalogOrigin(new URL("https://release-assets.githubusercontent.com/x")));
        require(InAppUpdateCatalog.allowedCatalogOrigin(new URL("https://objects.githubusercontent.com/x")));
        for(String bad:new String[]{"http://github.com/x","https://github.com.evil.example/x","https://github.com:444/x","https://user@github.com/x","https://github.com/x#fragment"})
            require(!InAppUpdateCatalog.allowedCatalogOrigin(new URL(bad)));
        System.out.println("PASS update catalog: higher/equal/stale versions, strict identity, URL, digest, size, redirects");
    }
}
