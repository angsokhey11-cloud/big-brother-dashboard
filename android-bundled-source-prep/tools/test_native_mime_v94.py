import pathlib,sys,subprocess,tempfile,re
p=pathlib.Path(sys.argv[1])
s=p.read_text()
a=s.index('    private String supportedMime(');b=s.index('    private void report(',a)
methods=s[a:b]
assert 'private String safeName(' in methods
harness='''public class MimeReview {
'''+methods+'''
 static void eq(String x,String y){if(!x.equals(y))throw new AssertionError(x+" != "+y);}
 interface Work{void run();}
 static void reject(Work w){try{w.run();throw new AssertionError("accepted unsupported format");}catch(IllegalArgumentException expected){}}
 public static void main(String[] args){
   MimeReview t=new MimeReview();
   String excel="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
   eq(t.supportedMime(excel,"Stock.xlsx"),excel);
   eq(t.supportedMime("text/csv;charset=utf-8","day.CSV"),"text/csv");
   eq(t.safeName("Stock.xlsx",excel),"Stock.xlsx");
   eq(t.safeName("ទំនិញ.csv","text/csv"),"ទំនិញ.csv");
   eq(t.supportedMime("image/png","Invoice.png"),"image/png");
   eq(t.safeName("Invoice.pdf","application/pdf"),"Invoice.pdf");
   reject(()->t.supportedMime(excel,"Stock.apk"));
   reject(()->t.supportedMime("text/csv","Stock.xlsx"));
   reject(()->t.supportedMime("application/vnd.android.package-archive","test.apk"));
   reject(()->t.supportedMime("text/html","test.html"));
   reject(()->t.supportedMime("application/octet-stream","test.apk"));
   String longName=t.safeName("ស្តុក".repeat(100)+".xlsx",excel);
   if(!longName.endsWith(".xlsx")||longName.getBytes(java.nio.charset.StandardCharsets.UTF_8).length>175)
     throw new AssertionError("Unsafe filename length");
   System.out.println("PASS xlsx/csv/legacy MIME, filename UTF8, unknown executable rejection");
 }
}
'''
with tempfile.TemporaryDirectory() as tmp:
 p=pathlib.Path(tmp)/'MimeReview.java';p.write_text(harness)
 subprocess.run(['javac',str(p)],check=True)
 subprocess.run(['java','-cp',tmp,'MimeReview'],check=True)
