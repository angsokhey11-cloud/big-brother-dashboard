package com.bigbrother.online;
import java.io.*;
import java.security.MessageDigest;
import java.util.ArrayList;

public final class TestVerifiedUpdatePayload {
    static void require(boolean b){if(!b)throw new AssertionError();}
    static String sha(byte[] b)throws Exception{return VerifiedUpdatePayload.hex(MessageDigest.getInstance("SHA-256").digest(b));}
    static void rejected(byte[] bytes,long size,String sha)throws Exception{
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        try{VerifiedUpdatePayload.copy(new ByteArrayInputStream(bytes),out,size,sha,p->{});throw new AssertionError("Bad payload accepted");}
        catch(IOException expected){require(out.size()<=Math.max(0,size));}
    }
    public static void main(String[] args)throws Exception{
        byte[] input=new byte[90000];for(int i=0;i<input.length;i++)input[i]=(byte)i;
        ByteArrayOutputStream out=new ByteArrayOutputStream();ArrayList<Integer> pct=new ArrayList<>();
        VerifiedUpdatePayload.copy(new ByteArrayInputStream(input),out,input.length,sha(input),pct::add);
        require(java.util.Arrays.equals(input,out.toByteArray())&&pct.get(pct.size()-1)==100);
        for(int i=1;i<pct.size();i++)require(pct.get(i)>pct.get(i-1));
        rejected(input,input.length-1,sha(input));
        rejected(input,input.length+1,sha(input));
        String before=sha(input);input[1]^=1;rejected(input,input.length,before);
        rejected(input,-1,before);rejected(input,InAppUpdateCatalog.LIMIT+1,before);
        Thread.currentThread().interrupt();try{rejected(input,input.length,sha(input));}finally{Thread.interrupted();}
        System.out.println("PASS bounded APK stream, actual progress, corrupted/truncated/oversized payload rejection, cancellation");
    }
}
