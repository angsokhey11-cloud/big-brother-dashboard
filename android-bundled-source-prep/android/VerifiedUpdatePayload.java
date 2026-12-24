package com.bigbrother.online;

import java.io.*;
import java.security.MessageDigest;
import java.util.Locale;
import java.util.function.IntConsumer;
import java.util.concurrent.TimeUnit;

/** Bounded streaming integrity check; no package installation or Android dependency. */
final class VerifiedUpdatePayload {
    static String hex(byte[] bytes){
        StringBuilder result=new StringBuilder();
        for(byte b:bytes)result.append(String.format(Locale.ROOT,"%02x",b&255));
        return result.toString();
    }
    static void copy(InputStream in,OutputStream out,long size,String expected,IntConsumer progress)throws Exception{
        if(size<=0||size>InAppUpdateCatalog.LIMIT||expected==null||!expected.matches("[0-9a-fA-F]{64}"))
            throw new IOException("Invalid payload metadata");
        MessageDigest digest=MessageDigest.getInstance("SHA-256");
        long total=0,started=System.nanoTime();
        int last=-1;
        byte[] buffer=new byte[32768];
        for(int n;(n=in.read(buffer))!=-1;){
            if(Thread.currentThread().isInterrupted()||System.nanoTime()-started>TimeUnit.MINUTES.toNanos(5))
                throw new IOException("Update interrupted or timed out");
            if(n==0)continue;
            total+=n;
            if(total>size)throw new IOException("APK exceeds approved size");
            digest.update(buffer,0,n);if(out!=null)out.write(buffer,0,n);
            int percent=(int)(total*100L/size);
            if(percent!=last){last=percent;progress.accept(percent);}
        }
        if(total!=size||!hex(digest.digest()).equalsIgnoreCase(expected))
            throw new IOException("APK size or checksum mismatch");
    }
    static void verify(File file,InAppUpdateCatalog offered)throws Exception{
        if(!file.isFile()||file.length()!=offered.size)throw new IOException("APK missing or size changed");
        try(InputStream in=new FileInputStream(file)){copy(in,null,offered.size,offered.sha256,p->{});}
    }
}
