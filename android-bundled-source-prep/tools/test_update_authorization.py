"""Exercise the actual offer matcher using Java, without Android or network."""
import pathlib, subprocess, tempfile
root=pathlib.Path(__file__).resolve().parents[1]
s=(root/"android/BundledUpdate.java").read_text()
offer=s[s.index("    static final class Offer {"):s.index("    BundledUpdate(Activity a)")]
method=s[s.index("    static boolean sameOffer("):s.index("    private void install(){")]
install=s[s.index("    private void install(){"):s.index("    void destroy(){")]
assert install.index("checkCatalog()")<install.index("sameOffer(current,selected)")<install.index("verify(file,selected.version)")<install.index("hashFile(file,selected)")<install.index("a.startActivity(i)")
assert "boolean verified=false;" in install and "catch(Exception ignored){}" in install
assert "if(!ok){file.delete();ready=null;offer=null;promptedVersion=0;" in install
body="""public class OfferTest {
"""+offer+method+"""
    public static void main(String[] args) {
        Offer a=new Offer(30030,100,"app.apk","https://example.test/app.apk","ab12");
        assert sameOffer(new Offer(30030,100,"app.apk","https://example.test/app.apk","AB12"),a);
        assert !sameOffer(null,a);
        assert !sameOffer(a,null);
        assert !sameOffer(new Offer(30031,100,a.name,a.url,a.digest),a);
        assert !sameOffer(new Offer(a.version,101,a.name,a.url,a.digest),a);
        assert !sameOffer(new Offer(a.version,a.size,"other.apk",a.url,a.digest),a);
        assert !sameOffer(new Offer(a.version,a.size,a.name,"https://other.test/app.apk",a.digest),a);
        assert !sameOffer(new Offer(a.version,a.size,a.name,a.url,"0000"),a);
        System.out.println("PASS exact offer match, withdrawn offer, version, size, name, URL and hash mismatches");
    }
}
"""
with tempfile.TemporaryDirectory() as td:
    p=pathlib.Path(td)/"OfferTest.java"
    p.write_text(body)
    subprocess.run(["javac",str(p)],check=True)
    subprocess.run(["java","-ea","-cp",td,"OfferTest"],check=True)
