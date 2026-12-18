import asc, json, sys, time
APP="6846535187"; GID="e1d58926-381a-44a8-97b8-fd30278b46d5"; WANT=sys.argv[1] if len(sys.argv)>1 else "1"
def ok(tag,s,d): print(tag, s, "" if s<300 else json.dumps(d)[:700], flush=True); return s<300
b=None
for i in range(110):
    s,d=asc.call("GET",f"/v1/builds?filter[app]={APP}&filter[version]={WANT}&fields[builds]=version,processingState,usesNonExemptEncryption")
    if d.get("data"):
        b=d["data"][0]; st=b["attributes"]["processingState"]
        if st!="PROCESSING": break
    time.sleep(5)
if not b: print("build not visible yet"); sys.exit(2)
print("build", b["id"], b["attributes"], flush=True)
if b["attributes"]["processingState"]!="VALID": sys.exit(3)
bid=b["id"]
s,d=asc.call("GET",f"/v1/builds/{bid}/betaBuildLocalizations")
wn="First public beta. Type the number of people you expect, tap Start and sweep the camera slowly across the group. Please tell us when the count is wrong (missed someone, counted someone twice) and how big the group was."
if d.get("data"):
    lid=d["data"][0]["id"]; s,d=asc.call("PATCH",f"/v1/betaBuildLocalizations/{lid}",{"data":{"type":"betaBuildLocalizations","id":lid,"attributes":{"whatsNew":wn}}})
else:
    s,d=asc.call("POST","/v1/betaBuildLocalizations",{"data":{"type":"betaBuildLocalizations","attributes":{"locale":"en-US","whatsNew":wn},"relationships":{"build":{"data":{"type":"builds","id":bid}}}}})
ok("whatsNew",s,d)
s,d=asc.call("POST",f"/v1/betaGroups/{GID}/relationships/builds",{"data":[{"type":"builds","id":bid}]}); ok("addToGroup",s,d)
s,d=asc.call("POST","/v1/betaAppReviewSubmissions",{"data":{"type":"betaAppReviewSubmissions","relationships":{"build":{"data":{"type":"builds","id":bid}}}}}); ok("submitForBetaReview",s,d)
s,d=asc.call("GET",f"/v1/builds/{bid}/buildBetaDetail"); print("betaDetail", d.get("data",{}).get("attributes"))
