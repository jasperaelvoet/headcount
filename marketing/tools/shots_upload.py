import asc, json, sys, os, glob, hashlib, requests, time
VERLOC="f5c7b85f-c253-4791-82e1-d3b496a93b25"; TYPE="APP_IPHONE_67"
files=sorted(glob.glob(sys.argv[1]+"/*.png"))
s,d=asc.call("GET",f"/v1/appStoreVersionLocalizations/{VERLOC}/appScreenshotSets")
sets=[x for x in d["data"] if x["attributes"]["screenshotDisplayType"]==TYPE]
if sets: sid=sets[0]["id"]
else:
    s,d=asc.call("POST","/v1/appScreenshotSets",{"data":{"type":"appScreenshotSets","attributes":{"screenshotDisplayType":TYPE},"relationships":{"appStoreVersionLocalization":{"data":{"type":"appStoreVersionLocalizations","id":VERLOC}}}}})
    assert s<300,(s,d); sid=d["data"]["id"]
# replace whatever is there
s,d=asc.call("GET",f"/v1/appScreenshotSets/{sid}/appScreenshots")
for x in d.get("data",[]):
    s2,_=asc.call("DELETE",f"/v1/appScreenshots/{x['id']}"); print("removed old",x["attributes"]["fileName"],s2)
ids=[]
for f in files:
    data=open(f,"rb").read()
    s,d=asc.call("POST","/v1/appScreenshots",{"data":{"type":"appScreenshots","attributes":{"fileName":os.path.basename(f),"fileSize":len(data)},"relationships":{"appScreenshotSet":{"data":{"type":"appScreenshotSets","id":sid}}}}})
    assert s<300,(s,json.dumps(d)[:400]); x=d["data"]; ids.append(x["id"])
    for op in x["attributes"]["uploadOperations"]:
        h={q["name"]:q["value"] for q in op["requestHeaders"]}
        r=requests.request(op["method"],op["url"],headers=h,data=data[op["offset"]:op["offset"]+op["length"]],timeout=300); assert r.status_code<300,(r.status_code,r.text[:200])
    s,d=asc.call("PATCH",f"/v1/appScreenshots/{x['id']}",{"data":{"type":"appScreenshots","id":x["id"],"attributes":{"uploaded":True,"sourceFileChecksum":hashlib.md5(data).hexdigest()}}})
    print(os.path.basename(f),"committed",s,flush=True)
s,d=asc.call("PATCH",f"/v1/appScreenshotSets/{sid}/relationships/appScreenshots",{"data":[{"type":"appScreenshots","id":i} for i in ids]}); print("order",s)
for _ in range(30):
    s,d=asc.call("GET",f"/v1/appScreenshotSets/{sid}/appScreenshots")
    st=[(x["attributes"]["fileName"],x["attributes"]["assetDeliveryState"]["state"]) for x in d["data"]]
    if all(a[1] in("COMPLETE","FAILED") for a in st): break
    time.sleep(5)
print(st)
