package com.persistsoft.pingstow

import android.app.Instrumentation
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.UUID

/** Run on a disposable emulator only. No archive contents are printed. */
class ArchiveChecks:Instrumentation(){
    private var mode=""
    override fun onCreate(arguments:Bundle?){
        super.onCreate(arguments)
        mode=arguments?.getString("case")?:""
        start()
    }
    private fun scale(c:android.content.Context,report:Bundle){
        val dbName="scale-${UUID.randomUUID()}.db"
        try {
            History(c,dbName).use { h->
                val db=h.writableDatabase
                val source=h.source(db,"org.example","Demo")
                val start=System.currentTimeMillis()
                val text=org.json.JSONObject().put("source","org.example").put("app","Demo")
                    .put("title","Örnek").put("posted",start)
                db.atomic {
                    db.compileStatement("INSERT INTO records(id,uuid,source) VALUES(?,?,?)").use { record->
                        record.bindString(3,source)
                        for(i in 1L..50000L){
                            record.bindLong(1,i);record.bindString(2,UUID.randomUUID().toString())
                            record.executeInsert()
                            h.add(db,i,text.put("time",start+i).put("body","Zaman çizelgesinde mesaj $i."),null)
                        }
                    }
                }
                report.putLong("seedMs",System.currentTimeMillis()-start)
                for((label,params) in listOf("home" to emptyMap<String,String>(),"old" to mapOf("q" to "mesaj 1."),"miss" to mapOf("q" to "never-here"))){
                    val t=System.currentTimeMillis()
                    val results=h.page(params)
                    report.putLong(label+"Ms",System.currentTimeMillis()-t)
                    check(results.size==when(label){"home"->50;"old"->1;else->0})
                }
                check(db.compileStatement("SELECT COUNT(*) FROM search_blocks").use{it.simpleQueryForLong()}==390L)
                val oldest=h.page(mapOf("q" to "mesaj 1.")).single()
                h.delete(mapOf("scope" to "version","id" to oldest["id"]))
                check(h.page(mapOf("q" to "mesaj 1.")).isEmpty())
                check(h.page(mapOf("q" to "mesaj 2.")).size==1)
                report.putString("scale","PASS")
            }
        } finally {c.deleteDatabase(dbName)}
    }
    private fun modules(c:android.content.Context,report:Bundle){
        check(Modules.names.none{Modules.enabled(c,it)})
        val history=History(c)
        fun count(k:String)=history.events(k,Long.MAX_VALUE).size
        fun flush(){
            val barrier=java.util.concurrent.CountDownLatch(1)
            Archive.submit(c){barrier.countDown()}
            check(barrier.await(10,java.util.concurrent.TimeUnit.SECONDS))
        }
        try {
            val before=count("system");val deviceBefore=count("device");val networkBefore=count("network")
            runOnMainSync { Modules.diagnostic(c,"OFF") }
            flush()
            check(count("system")==before)
            check(!Modules.usageAllowed(c))
            check(runCatching{Modules.set(c,"apps",true)}.isFailure)
            check(!Modules.enabled(c,"apps"))
            runOnMainSync {
                for(kind in listOf("system","developer","network","device"))Modules.set(c,kind,true)
                Modules.diagnostic(c,"QA-CONNECTED")
            }
            Thread.sleep(1600)
            flush()
            check(history.events("system",Long.MAX_VALUE).any{it.str("body")=="QA-CONNECTED"})
            report.putInt("deviceCount",count("device"));report.putInt("networkCount",count("network"));report.putBoolean("writeFailure",Archive.failed)
            check(count("device")>=deviceBefore+2 && history.events("device",Long.MAX_VALUE).take(2).any{it.str("body").startsWith("Pil %")})
            check(count("network")>=networkBefore+2 && history.events("network",Long.MAX_VALUE).take(2).any{it.str("body").contains("Cihaz toplamı")})
            check(count("developer")>0)
            runOnMainSync { for(kind in Modules.names)Modules.set(c,kind,false) }
            flush()
            val stopped=count("system")
            runOnMainSync { Modules.diagnostic(c,"OFF") }
            flush()
            check(count("system")==stopped)
            check(Modules.names.none{Modules.enabled(c,it)})
            report.putString("modules","PASS")
        } finally {
            runOnMainSync { for(kind in Modules.names)Modules.set(c,kind,false) }
            flush()
            Archive.prefs(c).edit().commit()
            history.close()
        }
    }
    private fun usage(c:android.content.Context,report:Bundle){
        check(Modules.usageAllowed(c))
        val since=System.currentTimeMillis()
        try {
            runOnMainSync { Modules.set(c,"apps",true) }
            Thread.sleep(1500)
            c.startActivity(android.content.Intent(android.provider.Settings.ACTION_SETTINGS)
                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
            Thread.sleep(32500)
            History(c).use { h->
                check(h.events("apps",Long.MAX_VALUE).any {it.num("time")>=since && it.str("body").contains("com.android.settings")})
            }
            report.putString("usage","PASS")
        } finally {
            runOnMainSync{Modules.set(c,"apps",false)}
            Archive.prefs(c).edit().commit()
        }
    }
    private fun upgrade(c:android.content.Context,report:Bundle){
        val name="upgrade-${UUID.randomUUID()}.db"
        try{
            val store=java.security.KeyStore.getInstance("AndroidKeyStore").apply{load(null)}
            val master=store.getKey("pingstow.archive.1",null) as javax.crypto.SecretKey
            c.openOrCreateDatabase(name,0,null).use { db->
                db.execSQL("CREATE TABLE entries(id INTEGER PRIMARY KEY, token TEXT, removed INTEGER)")
                db.execSQL("CREATE TABLE versions(id INTEGER PRIMARY KEY, entry INTEGER, payload BLOB)")
                db.execSQL("INSERT INTO entries VALUES(5,'fixture',NULL)")
                for(i in 1..2){
                    val obj=org.json.JSONObject().put("app","Demo").put("source","test.demo").put("title","Örnek")
                        .put("body","Mesaj $i").put("time",i).put("posted",i)
                    val cipher=javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(javax.crypto.Cipher.ENCRYPT_MODE,master)
                    cipher.updateAAD("5".toByteArray())
                    val sealed=cipher.iv+cipher.doFinal(obj.toString().toByteArray())
                    db.execSQL("INSERT INTO versions VALUES(?,5,?)",arrayOf(i,sealed))
                }
                db.version=1
            }
            History(c,name).use{ h->
                val oldest=h.page(mapOf("q" to "Mesaj 1")).single()
                check(oldest.num("versions")==2L && oldest["older"]==true)
                check(h.page(mapOf("id" to 5L)).first().str("body")=="Mesaj 2")
            }
            report.putString("v1ToFinal","PASS")
        } finally {c.deleteDatabase(name)}
    }

    override fun onStart(){
        val report=Bundle()
        val c=targetContext
        try{
            check(Build.FINGERPRINT.contains("generic") || Build.MODEL.contains("sdk_gphone") || Build.HARDWARE=="ranchu")
            if(mode=="upgrade"){upgrade(c,report)}else if(mode=="usage"){usage(c,report)}else if(mode=="cleanup"){val edit=Archive.prefs(c).edit();for(kind in Modules.names)edit.putBoolean("mod_$kind",false);check(edit.commit())}else if(mode=="modules"){modules(c,report)}else if(mode=="scale"){scale(c,report)}else if(mode=="verify"){
                History(c).use{h->
                    val rows=h.page(mapOf("q" to "LegacyNeedle"))
                    check(rows.size==1 && rows.first()["older"]==true)
                    val id=rows.first()["entry"]
                    val versions=h.page(mapOf("id" to id))
                    check(versions.any{it["body"]=="LegacyCurrent"})
                    report.putString("migration","PASS")
                    for(prefix in listOf("QuickTest","SleepTest","RebootTest")){
                        val hits=h.page(mapOf("q" to prefix))
                        report.putInt(prefix,hits.size)
                        report.putBoolean(prefix+"Removed",hits.any{it.num("removed")>0})
                    }
                }
            }else{
                val dbName="qa-${UUID.randomUUID()}.db"
                try { History(c,dbName).use { h->
                    h.writableDatabase
                    val now=System.currentTimeMillis()
                    fun add(id:String,body:String,at:Long=now,image:Bitmap?=null)=h.record(Capture(
                        id,"com.android.shell","Deneme",body,at,at,false,image))
                    check(add("a","Kapıdayım",now-100))
                    check(!add("a","Kapıdayım",now-99))
                    check(add("a","Bugün",now-98))
                    check(add("a","Kapıdayım",now-97))
                    check(h.closeEntry("a",now-96))
                    check(add("a","Yeniden",now-95))
                    check(h.page(emptyMap()).size==2)
                    val first=h.page(mapOf("q" to "BUGÜN")).single()
                    check(first.num("versions")==3L && first.num("removed")>0)
                    check(h.page(mapOf("q" to "kapidayim")).size==1)
                    val blob=Bitmap.createBitmap(16,16,Bitmap.Config.ARGB_8888)
                    check(add("pic","Örnek resim",now-94,blob))
                    val pic=h.page(mapOf("q" to "resim")).single()
                    check(h.picture(pic.num("id"))!!.isNotEmpty())
                    val start=System.currentTimeMillis()
                    repeat(120){check(add("id$it","yük $it",now+it))}
                    report.putLong("write120ms",System.currentTimeMillis()-start)
                    val recent=h.page(emptyMap())
                    check(recent.size==50)
                    val page2=h.page(mapOf("before" to recent.last()["time"],"cursor" to recent.last()["id"],"exclude" to recent.map{it["entry"]}))
                    check(page2.size==50 && page2.none{row->recent.any{it["entry"]==row["entry"]}})
                    check(h.page(mapOf("q" to "kapidayim")).size==1)
                    check(h.page(mapOf("from" to now+110,"to" to now+120)).size==10)
                    h.setPolicy("com.android.shell","hidden",true)
                    check(h.page(emptyMap()).isEmpty())
                    check(h.page(mapOf("source" to "com.android.shell")).size==50)
                    h.setPolicy("com.android.shell","hidden",false)
                    h.setPolicy("com.android.shell","blocked",true)
                    check(!add("blocked","Gizli"))
                    h.setPolicy("com.android.shell","blocked",false)
                    check(add("old","Eski",now-100L*86400000))
                    check(h.estimate(30)==1L)
                    h.prune(30)
                    check(h.page(mapOf("q" to "Eski")).isEmpty())
                    h.event("system","Event 1")
                    check(h.events("system",Long.MAX_VALUE).size==1)
                    val bytes=ByteArrayOutputStream()
                    val password=UUID.randomUUID().toString()
                    val count=Transfer(h).exportTo(bytes,password)
                    check(count==125)
                    val raw=bytes.toByteArray()
                    check(!String(raw).contains("Kapıdayım"))
                    h.delete(mapOf("scope" to "all"))
                    check(h.page(emptyMap()).isEmpty())
                    check(runCatching{Transfer(h).restore(ByteArrayInputStream(raw),password+"x")}.isFailure)
                    check(runCatching{Transfer(h).restore(ByteArrayInputStream(raw.copyOf(raw.size-1)),password)}.isFailure)
                    check(h.page(emptyMap()).isEmpty())
                    check(Transfer(h).restore(ByteArrayInputStream(raw),password)==count)
                    check(Transfer(h).restore(ByteArrayInputStream(raw),password)==0)
                    val restored=h.page(mapOf("q" to "resim")).single()
                    check(h.picture(restored.num("id"))!!.isNotEmpty())
                    h.delete(mapOf("scope" to "version","id" to restored.num("id")))
                    check(h.picture(restored.num("id"))==null)
                    report.putString("archive","PASS")
                }}finally{c.deleteDatabase(dbName)}
            }
            finish(-1,report)
        }catch(e:Throwable){
            report.putString("failure",e.javaClass.name+" "+e.stackTrace.take(5).joinToString())
            finish(0,report)
        }
    }
}





