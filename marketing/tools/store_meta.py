import asc, json, sys
APP="6846535187"; INFO="739faca0-7d10-440d-b81b-f90615c5720c"; INFOLOC="d00e3ffe-b85d-4d0b-90dc-074cdb4baba4"
VER="2958a33b-a3c3-49c5-9b1b-1415b76a4f8d"; VERLOC="f5c7b85f-c253-4791-82e1-d3b496a93b25"; SRC="6760567479"
def ok(tag,s,d): print(tag, s, "" if s<300 else json.dumps(d)[:500], flush=True); return s<300
NAME="Count Off: Group Head Counter"
SUB="Count your group in seconds"
PROMO="Type how many people you expect, sweep the camera across the group and know who's missing before the bus leaves. Faces never leave your iPhone."
KEYS="attendance,teacher,school trip,roll call,people,headcount,tally,field trip,bus,tour guide,class,camp"
DESC=open("description.txt").read().strip()
assert len(SUB)<=30 and len(PROMO)<=170 and len(KEYS)<=100 and len(DESC)<=4000, (len(SUB),len(PROMO),len(KEYS),len(DESC))
# categories
s,d=asc.call("PATCH",f"/v1/appInfos/{INFO}",{"data":{"type":"appInfos","id":INFO,"relationships":{"primaryCategory":{"data":{"type":"appCategories","id":"UTILITIES"}},"secondaryCategory":{"data":{"type":"appCategories","id":"EDUCATION"}}}}}); ok("categories",s,d)
# subtitle
s,d=asc.call("PATCH",f"/v1/appInfoLocalizations/{INFOLOC}",{"data":{"type":"appInfoLocalizations","id":INFOLOC,"attributes":{"name":NAME,"subtitle":SUB}}}); ok("name and subtitle",s,d)
# age rating
NONE=["alcoholTobaccoOrDrugUseOrReferences","contests","gamblingSimulated","gunsOrOtherWeapons","medicalOrTreatmentInformation","profanityOrCrudeHumor","sexualContentGraphicAndNudity","sexualContentOrNudity","horrorOrFearThemes","matureOrSuggestiveThemes","violenceCartoonOrFantasy","violenceRealisticProlongedGraphicOrSadistic","violenceRealistic"]
FALSE=["advertising","gambling","healthOrWellnessTopics","lootBox","messagingAndChat","parentalControls","ageAssurance","unrestrictedWebAccess","userGeneratedContent"]
a={k:"NONE" for k in NONE}; a.update({k:False for k in FALSE})
s,d=asc.call("PATCH",f"/v1/ageRatingDeclarations/{INFO}",{"data":{"type":"ageRatingDeclarations","id":INFO,"attributes":a}}); ok("ageRating",s,d)
s,d=asc.call("GET",f"/v1/appInfos/{INFO}"); print(" rating now:", d["data"]["attributes"].get("appStoreAgeRating"))
# content rights
s,d=asc.call("PATCH",f"/v1/apps/{APP}",{"data":{"type":"apps","id":APP,"attributes":{"contentRightsDeclaration":"DOES_NOT_USE_THIRD_PARTY_CONTENT"}}}); ok("contentRights",s,d)
# version: copyright + texts
s,d=asc.call("PATCH",f"/v1/appStoreVersions/{VER}",{"data":{"type":"appStoreVersions","id":VER,"attributes":{"copyright":"2026 Jasper Aelvoet","releaseType":"MANUAL"}}}); ok("version",s,d)
s,d=asc.call("PATCH",f"/v1/appStoreVersionLocalizations/{VERLOC}",{"data":{"type":"appStoreVersionLocalizations","id":VERLOC,"attributes":{"description":DESC,"keywords":KEYS,"promotionalText":PROMO}}}); ok("texts",s,d)
# review detail: contact copied from the owner's released app (Apple -> Apple, not printed)
s,d=asc.call("GET",f"/v1/apps/{SRC}/appStoreVersions?limit=1&include=appStoreReviewDetail"); src=[x for x in d["included"] if x["type"]=="appStoreReviewDetails"][0]["attributes"]
ra={k:src[k] for k in ("contactFirstName","contactLastName","contactPhone","contactEmail")}
ra.update(demoAccountRequired=False, notes="No account or sign-in. Enter how many people you expect, tap Start, allow the camera and sweep it slowly across a group of people (a group photo on a screen works too). The app counts each distinct face once and asks the user to confirm when it is unsure whether two faces are the same person. All processing happens on-device with Vision and a Core ML model. The app has no network code; face data is held in memory only and erased when the user taps Finish. No photos are saved.")
s,d=asc.call("GET",f"/v1/appStoreVersions/{VER}/appStoreReviewDetail")
if s==200 and d.get("data"):
    rid=d["data"]["id"]; s,d=asc.call("PATCH",f"/v1/appStoreReviewDetails/{rid}",{"data":{"type":"appStoreReviewDetails","id":rid,"attributes":ra}})
else:
    s,d=asc.call("POST","/v1/appStoreReviewDetails",{"data":{"type":"appStoreReviewDetails","attributes":ra,"relationships":{"appStoreVersion":{"data":{"type":"appStoreVersions","id":VER}}}}})
ok("reviewDetail",s,d)
