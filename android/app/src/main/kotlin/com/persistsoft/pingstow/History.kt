package com.persistsoft.pingstow

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.UUID
import java.util.Locale
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

internal typealias Data = Map<String,Any?>
internal fun Data.num(k:String, default:Long=0) = (get(k) as? Number)?.toLong() ?: default
internal fun Data.str(k:String) = get(k) as? String ?: ""
internal fun hash(s:String) = Base64.encodeToString(
    MessageDigest.getInstance("SHA-256").digest(s.toByteArray()), Base64.NO_WRAP)
internal fun fold(s:String) = s.lowercase(Locale.ROOT).replace("i\u0307","i").replace('ı','i')
internal fun SQLiteDatabase.change(sql:String,vararg args:Any?) = execSQL(sql,args)
internal fun <T> SQLiteDatabase.atomic(action:()->T):T {
    beginTransactionNonExclusive()
    try { val value=action(); setTransactionSuccessful(); return value }
    finally { endTransaction() }
}

internal class History(val app:Context, name:String="history.db") : SQLiteOpenHelper(app,name,null,3) {
    private val index=SearchIndex(this)
    init { setWriteAheadLoggingEnabled(true) }
    private val master: SecretKey by lazy {
        val alias="pingstow.archive.1"
        val store=KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.getKey(alias,null) as? SecretKey ?: KeyGenerator.getInstance("AES","AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setKeySize(256).build())
            generateKey()
        }
    }
    @Volatile private var session: SecretKey?=null
    private fun encrypt(k:SecretKey,aad:String,b:ByteArray):ByteArray {
        val c=Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE,k)
        c.updateAAD(aad.toByteArray())
        return c.iv+c.doFinal(b)
    }
    private fun decrypt(k:SecretKey,aad:String,b:ByteArray):ByteArray {
        val c=Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE,k,GCMParameterSpec(128,b,0,12))
        c.updateAAD(aad.toByteArray())
        return c.doFinal(b,12,b.size-12)
    }
    private fun newKey(db:SQLiteDatabase) {
        db.execSQL("CREATE TABLE vault(wrapped BLOB NOT NULL)")
        val secret=ByteArray(32).also { SecureRandom().nextBytes(it) }
        db.change("INSERT INTO vault VALUES(?)", encrypt(master,"archive-v2",secret))
        session=SecretKeySpec(secret,"AES")
        secret.fill(0)
    }
    override fun onOpen(db:SQLiteDatabase) {
        db.rawQuery("SELECT wrapped FROM vault",null).use {
            check(it.moveToFirst())
            session=SecretKeySpec(decrypt(master,"archive-v2",it.getBlob(0)),"AES")
        }
    }
    fun pack(aad:String,b:ByteArray)=encrypt(checkNotNull(session),aad,b)
    fun unpack(aad:String,b:ByteArray)=decrypt(checkNotNull(session),aad,b)
    fun decode(id:Long,b:ByteArray)=JSONObject(String(unpack("text:$id",b),Charsets.UTF_8))
    private fun schema(db:SQLiteDatabase){
        newKey(db)
        db.execSQL("CREATE TABLE sources(code TEXT PRIMARY KEY,info BLOB NOT NULL,hidden INTEGER DEFAULT 0,blocked INTEGER DEFAULT 0)")
        db.execSQL("CREATE TABLE records(id INTEGER PRIMARY KEY AUTOINCREMENT,uuid TEXT UNIQUE NOT NULL,token TEXT,source TEXT NOT NULL,removed INTEGER,favorite INTEGER DEFAULT 0)")
        db.execSQL("CREATE INDEX active ON records(token,removed)")
        db.execSQL("CREATE INDEX origin ON records(source)")
        db.execSQL("CREATE TABLE changes(id INTEGER PRIMARY KEY AUTOINCREMENT,record INTEGER NOT NULL,at INTEGER NOT NULL,body BLOB NOT NULL,picture BLOB,uuid TEXT UNIQUE NOT NULL)")
        SearchIndex.create(db)
        db.execSQL("CREATE INDEX timeline ON changes(at DESC,id DESC)")
        db.execSQL("CREATE INDEX versionsByRecord ON changes(record,at DESC,id DESC)")
        db.execSQL("CREATE TABLE events(id INTEGER PRIMARY KEY AUTOINCREMENT,kind TEXT NOT NULL,at INTEGER NOT NULL,info BLOB NOT NULL)")
        db.execSQL("CREATE INDEX eventType ON events(kind,id)")
    }
    override fun onCreate(db:SQLiteDatabase)=schema(db)
    override fun onUpgrade(db:SQLiteDatabase,oldVersion:Int,newVersion:Int){
        check(newVersion==3)
        if(oldVersion==2){
            SearchIndex.create(db)
            val last=db.compileStatement("SELECT COALESCE(MAX(id),0) FROM changes").use{it.simpleQueryForLong()}
            var id=SearchIndex.SIZE
            while(id<=last){index.writeBlock(db,id);id+=SearchIndex.SIZE}
            return
        }
        check(oldVersion==1)
        schema(db)
        var count=0L
        db.rawQuery("SELECT e.id,e.token,e.removed,v.payload FROM entries e JOIN versions v ON v.entry=e.id ORDER BY v.id",null).use { cursor ->
            while(cursor.moveToNext()){
                val id=cursor.getLong(0)
                val obj=JSONObject(String(decrypt(master,id.toString(),cursor.getBlob(3)),Charsets.UTF_8))
                val source=source(db,obj.getString("source"),obj.getString("app"))
                db.change("INSERT OR IGNORE INTO records(id,uuid,token,source,removed) VALUES(?,?,?,?,?)",
                    id,uuid(),cursor.getString(1),source,if(cursor.isNull(2))null else cursor.getLong(2))
                add(db,id,obj,null)
                count++
            }
        }
        check(db.compileStatement("SELECT COUNT(*) FROM versions").use{it.simpleQueryForLong()}==count)
        check(db.compileStatement("SELECT COUNT(*) FROM changes").use{it.simpleQueryForLong()}==count)
        db.execSQL("DROP TABLE versions")
        db.execSQL("DROP TABLE entries")
    }
    private fun uuid()=UUID.randomUUID().toString()
    fun source(db:SQLiteDatabase,pkg:String,label:String):String {
        val code=hash(pkg)
        if(db.rawQuery("SELECT 1 FROM sources WHERE code=?",arrayOf(code)).use{it.moveToFirst()})return code
        val value=JSONObject().put("source",pkg).put("app",label).toString()
        db.change("INSERT OR IGNORE INTO sources(code,info) VALUES(?,?)",code,pack("source:$code",value.toByteArray()))
        return code
    }
    fun add(db:SQLiteDatabase,id:Long,data:JSONObject,image:ByteArray?,key:String=uuid()){
        val bytes=pack("text:$id",data.toString().toByteArray())
        db.change("INSERT INTO changes(record,at,body,picture,uuid) VALUES(?,?,?,?,?)",
            id,data.getLong("time"),bytes,image?.let{pack("pic:$id",it)},key)
        val inserted=db.compileStatement("SELECT last_insert_rowid()").use{it.simpleQueryForLong()}
        if(inserted%SearchIndex.SIZE==0L)index.writeBlock(db,inserted)
    }
    fun blocked(code:String)=readableDatabase.rawQuery("SELECT blocked FROM sources WHERE code=?",arrayOf(code)).use{
        it.moveToFirst() && it.getInt(0)==1
    }
    fun record(item:Capture):Boolean {
        val db=writableDatabase
        val filter=hash(item.pkg)
        if(blocked(filter))return false
        val image=item.image()
        return db.atomic {
            if(blocked(filter))return@atomic false
            val token=hash(item.systemKey)
            val existing=db.rawQuery("SELECT id FROM records WHERE token=? AND removed IS NULL",arrayOf(token)).use{
                if(it.moveToFirst())it.getLong(0) else null
            }
            val last=existing?.let{id->db.rawQuery("SELECT body FROM changes WHERE record=? ORDER BY id DESC LIMIT 1",arrayOf(id.toString())).use{
                if(it.moveToFirst())decode(id,it.getBlob(0)) else null
            }}
            val fingerprint=image?.let { Base64.encodeToString(MessageDigest.getInstance("SHA-256").digest(it),Base64.NO_WRAP) }.orEmpty()
            if(last!=null && last.optString("title")==item.title && last.optString("body")==item.body &&
                last.optString("image")==fingerprint)return@atomic false
            val label=last?.optString("app") ?: runCatching {
                val pm=app.packageManager
                pm.getApplicationLabel(pm.getApplicationInfo(item.pkg,0)).toString()
            }.getOrDefault(item.pkg)
            val id=existing ?: run {
                val code=source(db,item.pkg,label)
                db.change("INSERT INTO records(uuid,token,source) VALUES(?,?,?)",uuid(),token,code)
                db.compileStatement("SELECT last_insert_rowid()").use { it.simpleQueryForLong() }
            }
            val data=JSONObject().put("app",label).put("source",item.pkg).put("title",item.title)
                .put("body",item.body).put("time",item.time).put("posted",item.posted)
                .put("observed",item.observed).put("image",fingerprint)
            add(db,id,data,image)
            true
        }
    }
    fun closeEntry(key:String,at:Long)=writableDatabase.compileStatement(
        "UPDATE records SET removed=? WHERE token=? AND removed IS NULL").use {
        it.bindLong(1,at); it.bindString(2,hash(key)); it.executeUpdateDelete()>0
    }
    fun closeMissing(live:Set<String>){
        val db=writableDatabase
        db.atomic{
            val absent=mutableListOf<Long>()
            db.rawQuery("SELECT id,token FROM records WHERE token IS NOT NULL AND removed IS NULL",null).use{
                while(it.moveToNext()) if(it.getString(1) !in live) absent.add(it.getLong(0))
            }
            for(id in absent)db.change("UPDATE records SET token=NULL WHERE id=?",id)
        }
    }
    fun sources():List<Data>{
        val db=readableDatabase
        val rows=mutableListOf<Data>()
        db.rawQuery("SELECT code,info,hidden,blocked,(SELECT COUNT(*) FROM records WHERE source=s.code) FROM sources s",null).use{
            while(it.moveToNext()){
                val code=it.getString(0)
                val item=JSONObject(String(unpack("source:$code",it.getBlob(1)),Charsets.UTF_8))
                rows.add(mapOf("source" to item.getString("source"),"app" to item.getString("app"),
                    "hidden" to (it.getInt(2)==1),"blocked" to (it.getInt(3)==1),"count" to it.getLong(4)))
            }
        }
        return rows.sortedBy { fold(it.str("app")) }
    }
    fun setPolicy(pkg:String,flag:String,value:Boolean){
        require(flag=="hidden" || flag=="blocked")
        val db=writableDatabase
        db.atomic {
            val code=source(db,pkg,pkg)
            db.change("UPDATE sources SET $flag=? WHERE code=?",if(value)1 else 0,code)
            if(flag=="blocked" && value)db.change("UPDATE records SET token=NULL WHERE source=?",code)
        }
    }
    fun page(args:Data):List<Data>{
        val id=args.num("id")
        val find=if(id==0L)fold(args.str("q").trim()) else ""
        val pkg=args.str("source")
        val limit=args.num("limit",50).coerceIn(1,250).toInt()
        val db=readableDatabase
        val where=mutableListOf<String>()
        val params=mutableListOf<String>()
        if(id>0) {where.add("r.id=?");params.add(id.toString())}
        else {
            if(pkg.isEmpty())where.add("s.hidden=0") else {where.add("r.source=?");params.add(hash(pkg))}
            if(args["star"]==true)where.add("r.favorite=1")
            where.add("v.at>=? AND v.at<?")
            params.add(args.num("from").toString());params.add(args.num("to",Long.MAX_VALUE).toString())
        }
        val matching=if(find.isEmpty())null else index.matches(db,find)
        if(matching!=null && matching.isEmpty())return emptyList()
        // Long values here come only from local database row ids.
        if(matching!=null && matching.size<=500)where.add("v.id IN ("+matching.joinToString(",")+")")
        val before=args.num("before")
        if(before>0){
            where.add("(v.at<? OR (v.at=? AND v.id<?))")
            params.add(before.toString());params.add(before.toString());params.add(args.num("cursor").toString())
        }
        val seen=(args["exclude"] as? List<*>)?.mapNotNull{(it as? Number)?.toLong()}?.toMutableSet() ?: mutableSetOf()
        val sql="""SELECT v.id,r.id,r.favorite,r.removed,v.body,v.picture IS NOT NULL,
             (SELECT COUNT(*) FROM changes c WHERE c.record=r.id),
             (SELECT MAX(id) FROM changes c WHERE c.record=r.id)
             FROM changes v JOIN records r ON r.id=v.record JOIN sources s ON s.code=r.source
             WHERE ${where.joinToString(" AND ")} ORDER BY v.at DESC,v.id DESC"""
        val rows=mutableListOf<Data>()
        db.rawQuery(sql,params.toTypedArray()).use{
            while(it.moveToNext() && rows.size<limit){
                val entry=it.getLong(1)
                if(id==0L && entry in seen)continue
                if(matching!=null && it.getLong(0) !in matching)continue
                val obj=decode(entry,it.getBlob(4))
                if(find.isNotEmpty() && listOf("app","source","title","body").none{k->fold(obj.optString(k)).contains(find)})continue
                if(id==0L)seen.add(entry)
                rows.add(mapOf("id" to it.getLong(0),"entry" to entry,"star" to (it.getInt(2)==1),
                    "removed" to it.getLong(3),"picture" to (it.getInt(5)==1),"versions" to it.getInt(6),
                    "older" to (it.getLong(7)!=it.getLong(0)),"app" to obj.optString("app"),
                    "source" to obj.optString("source"),"time" to obj.getLong("time"),"posted" to obj.optLong("posted"),
                    "title" to obj.optString("title"),"body" to obj.optString("body"),"observed" to obj.optBoolean("observed")))
            }
        }
        return rows
    }
    fun picture(id:Long):ByteArray?=readableDatabase.rawQuery(
        "SELECT record,picture FROM changes WHERE id=? AND picture IS NOT NULL",arrayOf(id.toString())).use{
            if(it.moveToFirst())unpack("pic:${it.getLong(0)}",it.getBlob(1)) else null
        }
    fun delete(args:Data){
        val db=writableDatabase
        db.atomic{
            when(args.str("scope")){
                "source"->db.change("DELETE FROM changes WHERE record IN (SELECT id FROM records WHERE source=?)",hash(args.str("source")))
                "entry"->db.change("DELETE FROM changes WHERE record=?",args.num("id"))
                "version"->db.change("DELETE FROM changes WHERE id=?",args.num("id"))
                "events"->db.change("DELETE FROM events WHERE kind=?",args.str("kind"))
                "all"->{db.execSQL("DELETE FROM changes");db.execSQL("DELETE FROM events"); Archive.failed=false}
                else->error("invalid scope")
            }
            clean(db)
        }
    }
    private fun clean(db:SQLiteDatabase){
        db.execSQL("DELETE FROM records WHERE NOT EXISTS (SELECT 1 FROM changes WHERE record=records.id)")
        db.execSQL("DELETE FROM sources WHERE hidden=0 AND blocked=0 AND NOT EXISTS (SELECT 1 FROM records WHERE source=sources.code)")
    }
    private fun cutoff(days:Long)=System.currentTimeMillis()-days*86400000L
    fun estimate(days:Long):Long {
        if(days<=0)return 0L
        val db=readableDatabase
        return db.compileStatement("SELECT (SELECT COUNT(*) FROM changes WHERE at<?)+(SELECT COUNT(*) FROM events WHERE at<?)").use{
            it.bindLong(1,cutoff(days));it.bindLong(2,cutoff(days));it.simpleQueryForLong()
        }
    }
    fun prune(days:Long) {
        if(days<=0)return
        require(days in listOf(7L,30L,90L))
        val db=writableDatabase
        db.atomic {
            db.change("DELETE FROM changes WHERE at<?",cutoff(days))
            db.change("DELETE FROM events WHERE at<?",cutoff(days))
            clean(db)
        }
    }
    fun event(kind:String,text:String,at:Long=System.currentTimeMillis()){
        val db=writableDatabase
        db.change("INSERT INTO events(kind,at,info) VALUES(?,?,?)",kind,at,pack("log:$kind",text.take(8192).toByteArray()))
        db.change("DELETE FROM events WHERE kind=? AND id < (SELECT id FROM events WHERE kind=? ORDER BY id DESC LIMIT 1 OFFSET 1999)",kind,kind)
    }
    fun events(kind:String,before:Long):List<Data>{
        val out=mutableListOf<Data>()
        readableDatabase.rawQuery("SELECT id,at,info FROM events WHERE kind=? AND id<? ORDER BY id DESC LIMIT 100",arrayOf(kind,before.toString())).use{
            while(it.moveToNext())out.add(mapOf("id" to it.getLong(0),"time" to it.getLong(1),
                "body" to String(unpack("log:$kind",it.getBlob(2)),Charsets.UTF_8)))
        }
        return out
    }
}

