package com.persistsoft.pingstow

import android.net.Uri
import android.util.Base64
import org.json.JSONObject
import java.io.*
import java.security.SecureRandom
import java.util.UUID
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.Cipher

/** Single-use salt per export. Authenticated sequence numbers prevent reordering.
 * A sealed empty block terminates the stream. Import is one atomic transaction. */
internal class Transfer(private val h:History){
    private fun derive(password:String,salt:ByteArray):SecretKeySpec{
        require(password.length in 12..256)
        val spec=PBEKeySpec(password.toCharArray(),salt,600000,256)
        try {
            val key=SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded
            return SecretKeySpec(key,"AES").also{key.fill(0)}
        } finally {spec.clearPassword()}
    }
    private fun uuid(value:String):String {
        require(UUID.fromString(value).toString()==value)
        return value
    }
    private val magic="PingStow/1".toByteArray()
    private fun cipher(k:SecretKeySpec,index:Long,mode:Int):Cipher{
        val nonce=java.nio.ByteBuffer.allocate(12).putInt(1).putLong(index).array()
        return Cipher.getInstance("AES/GCM/NoPadding").apply{
            init(mode,k,GCMParameterSpec(128,nonce))
            updateAAD(magic)
        }
    }
    fun exportTo(stream:OutputStream,password:String):Int{
        val db=h.readableDatabase
        var rows=0
        val salt=ByteArray(32).also{SecureRandom().nextBytes(it)}
        val k=derive(password,salt)
        DataOutputStream(stream.buffered()).use{out->
            out.write(magic);out.write(salt)
            fun emit(bytes:ByteArray){
                val block=cipher(k,rows.toLong(),Cipher.ENCRYPT_MODE).doFinal(bytes)
                out.writeInt(block.size);out.write(block)
            }
            db.rawQuery("""SELECT r.id,r.uuid,r.favorite,r.removed,v.uuid,v.body,v.picture
                FROM records r JOIN changes v ON r.id=v.record ORDER BY v.id""",null).use{
                while(it.moveToNext()){
                    val id=it.getLong(0)
                    val data=h.decode(id,it.getBlob(5))
                    data.put("group",it.getString(1)).put("star",it.getInt(2))
                        .put("removed",it.getLong(3)).put("item",it.getString(4))
                    if(!it.isNull(6))data.put("jpeg",Base64.encodeToString(h.unpack("pic:$id",it.getBlob(6)),Base64.NO_WRAP))
                    emit(data.toString().toByteArray())
                    rows++
                }
            }
            emit(ByteArray(0))
        }
        return rows
    }
    fun restore(stream:InputStream,password:String):Int{
        val db=h.writableDatabase
        return DataInputStream(stream.buffered()).use{input->
            require(ByteArray(magic.size).also{input.readFully(it)}.contentEquals(magic))
            val k=derive(password,ByteArray(32).also{input.readFully(it)})
            db.atomic{
                var index=0L
                var imported=0
                while(true){
                    val size=input.readInt()
                    require(size in 16..1048576)
                    val block=ByteArray(size).also{input.readFully(it)}
                    val bytes=cipher(k,index++,Cipher.DECRYPT_MODE).doFinal(block)
                    if(bytes.isEmpty())break
                    val item=JSONObject(String(bytes,Charsets.UTF_8))
                    val key=uuid(item.getString("item"))
                    if(db.rawQuery("SELECT 1 FROM changes WHERE uuid=?",arrayOf(key)).use{it.moveToFirst()})continue
                    val group=uuid(item.getString("group"))
                    val pkg=item.getString("source")
                    val label=item.getString("app")
                    require(pkg.length in 1..512 && label.length<=1024 && item.getLong("time")>0)
                    require(item.getString("title").length<=32768 && item.getString("body").length<=250000)
                    val source=h.source(db,pkg,label)
                    db.change("INSERT OR IGNORE INTO records(uuid,source,favorite,removed) VALUES(?,?,?,?)",
                        group,source,item.optInt("star").coerceIn(0,1),item.optLong("removed").takeIf{it>0})
                    val id=db.rawQuery("SELECT id FROM records WHERE uuid=? AND source=?",arrayOf(group,source)).use{
                        require(it.moveToFirst());it.getLong(0)
                    }
                    val image=(item.remove("jpeg") as? String)?.let{Base64.decode(it,Base64.NO_WRAP)}
                    require(image==null || image.size<=524288)
                    for(field in listOf("item","group","star","removed"))item.remove(field)
                    h.add(db,id,item,image,key); imported++
                }
                require(input.read()==-1)
                imported
            }
        }
    }
    fun run(uri:Uri,mode:String,password:String,kind:String):Int {
        val resolver=h.app.contentResolver
        require(uri.scheme=="content")
        return when(mode){
            "backup"->requireNotNull(resolver.openOutputStream(uri,"wt")).use{exportTo(it,password)}
            "restore"->requireNotNull(resolver.openInputStream(uri)).use{restore(it,password)}
            else->{
                require(kind=="system" || kind=="developer")
                val data=requireNotNull(resolver.openInputStream(uri)).use{input->
                    val out=ByteArrayOutputStream()
                    val buffer=ByteArray(4096)
                    while(true){
                        val n=input.read(buffer)
                        if(n<0)break
                        require(out.size()+n<=262144)
                        out.write(buffer,0,n)
                    }
                    out.toString("UTF-8")
                }
                require(!data.contains('\u0000'))
                val lines=data.lineSequence().filter{it.isNotBlank()}.take(501).toList()
                require(lines.size in 1..500)
                val privateField=Regex("(?i)(password|token|authorization|secret|api[_-]?key|cookie|parola)\\s*[\"']?\\s*[:=]")
                h.writableDatabase.atomic{
                    for(line in lines){
                        check(Modules.enabled(h.app,kind))
                        h.event(kind,if(privateField.containsMatchIn(line))"[Hassas alan gizlendi]" else line)
                    }
                }
                lines.size
            }
        }
    }
}
