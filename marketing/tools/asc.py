#!/usr/bin/env python3
"""Tiny App Store Connect API client. usage: asc.py METHOD PATH [json-body|@file]"""
import sys, json, time, os, jwt, requests
# Your own App Store Connect API key: ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH (the .p8 file).
KID=os.environ["ASC_KEY_ID"]; ISS=os.environ["ASC_ISSUER_ID"]
KEY=open(os.path.expanduser(os.environ["ASC_KEY_PATH"])).read()
def token():
    now=int(time.time())
    return jwt.encode({"iss":ISS,"iat":now,"exp":now+900,"aud":"appstoreconnect-v1"},KEY,algorithm="ES256",headers={"kid":KID,"typ":"JWT"})
def call(method, path, body=None):
    url = path if path.startswith("http") else "https://api.appstoreconnect.apple.com"+path
    r=requests.request(method,url,headers={"Authorization":"Bearer "+token(),"Content-Type":"application/json"},data=json.dumps(body) if body is not None else None,timeout=60)
    try: return r.status_code, r.json()
    except Exception: return r.status_code, r.text
if __name__=="__main__":
    m,p=sys.argv[1],sys.argv[2]
    b=None
    if len(sys.argv)>3:
        a=sys.argv[3]; b=json.load(open(a[1:])) if a.startswith("@") else json.loads(a)
    s,j=call(m,p,b); print(s); print(json.dumps(j,indent=1) if not isinstance(j,str) else j)
