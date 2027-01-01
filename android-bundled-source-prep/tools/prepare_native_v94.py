"""Review-only V94 source delta; only two report MIME types and suffixes."""
from pathlib import Path
import sys
p=Path(sys.argv[1])
s=p.read_text()
def once(a,b):
 global s
 assert s.count(a)==1,(a,s.count(a))
 s=s.replace(a,b,1)
once('else if(lower.endsWith(".txt"))byName="text/plain";','''else if(lower.endsWith(".txt"))byName="text/plain";
        else if(lower.endsWith(".xlsx"))byName="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
        else if(lower.endsWith(".csv"))byName="text/csv";''')
# New formats require the matching safe extension. Keep existing PDF/PNG behavior.
once('        boolean allowed=mime.equals("application/pdf")', '''        if(mime.equals("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")||mime.equals("text/csv")){
            if(!byName.equals(mime))throw new IllegalArgumentException("File name and MIME type disagree.");
            return mime;
        }
        boolean allowed=mime.equals("application/pdf")''')
once('pdf|png|jpe?g|webp|gif|zip|txt','pdf|png|jpe?g|webp|gif|zip|txt|xlsx|csv')
once('            case "text/plain":ext=".txt";break;', '''            case "text/plain":ext=".txt";break;
            case "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet":ext=".xlsx";break;
            case "text/csv":ext=".csv";break;''')
# No permission, app updater, origin, file-provider, max size, action, share or print changes.
p.write_text(s)
