package com.persistsoft.pingstow

import android.database.sqlite.SQLiteDatabase
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer

/**
 * Full blocks share an authenticated, encrypted search projection. An incomplete
 * tail, very large rows and invalidated blocks are always scanned from source.
 * The projection is disposable. Deleting even one version drops its whole block.
 */
internal class SearchIndex(private val history:History) {
    companion object {
        const val SIZE=128L
        private const val CAP=524288
        fun create(db:SQLiteDatabase) {
            db.execSQL("CREATE TABLE IF NOT EXISTS search_blocks(first_id INTEGER PRIMARY KEY, payload BLOB NOT NULL)")
            db.execSQL("""CREATE TRIGGER IF NOT EXISTS invalidate_search AFTER DELETE ON changes
                BEGIN DELETE FROM search_blocks WHERE first_id=1+((OLD.id-1)/128)*128; END""")
        }
    }

    private fun normalized(data:org.json.JSONObject)=
        fold(listOf("app","source","title","body").joinToString("\u0000"){data.optString(it)})

    fun writeBlock(db:SQLiteDatabase,last:Long) {
        val first=last-SIZE+1
        val bytes=ByteArrayOutputStream()
        val output=DataOutputStream(bytes)
        db.rawQuery("SELECT id,record,body FROM changes WHERE id BETWEEN ? AND ? ORDER BY id",
            arrayOf(first.toString(),last.toString())).use { cursor->
            while(cursor.moveToNext()){
                val text=normalized(history.decode(cursor.getLong(1),cursor.getBlob(2))).toByteArray()
                if(bytes.size()+text.size+12>CAP)return
                output.writeLong(cursor.getLong(0))
                output.writeInt(text.size)
                output.write(text)
            }
        }
        if(bytes.size()>0)db.change("INSERT OR REPLACE INTO search_blocks VALUES(?,?)",
            first,history.pack("search:$first",bytes.toByteArray()))
    }

    fun matches(db:SQLiteDatabase,query:String):Set<Long> {
        val result=hashSetOf<Long>()
        val term=query.toByteArray()
        db.rawQuery("SELECT first_id,payload FROM search_blocks",null).use { blocks->
            while(blocks.moveToNext()){
                val first=blocks.getLong(0)
                val bytes=history.unpack("search:$first",blocks.getBlob(1))
                val input=ByteBuffer.wrap(bytes)
                while(input.remaining()>0){
                    val id=input.long
                    val length=input.int
                    val start=input.position()
                    val end=start+length
                    if(contains(bytes,start,end,term))result.add(id)
                    input.position(end)
                }
            }
        }
        db.rawQuery("""SELECT id,record,body FROM changes v WHERE NOT EXISTS
            (SELECT 1 FROM search_blocks b WHERE b.first_id=1+((v.id-1)/128)*128)""",null).use { cursor->
            while(cursor.moveToNext()){
                val data=history.decode(cursor.getLong(1),cursor.getBlob(2))
                if(normalized(data).contains(query))result.add(cursor.getLong(0))
            }
        }
        return result
    }
    private fun contains(bytes:ByteArray,start:Int,end:Int,term:ByteArray):Boolean {
        if(term.isEmpty())return true
        var pos=start
        while(pos<=end-term.size) {
            if(bytes[pos]==term[0]){
                var i=1
                while(i<term.size && bytes[pos+i]==term[i])i++
                if(i==term.size)return true
            }
            pos++
        }
        return false
    }
}
