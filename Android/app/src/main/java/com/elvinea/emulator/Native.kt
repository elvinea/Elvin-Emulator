package com.elvinea.emulator

import android.graphics.Bitmap

/** The C engine: mGBA, melonDS and the cheat library's JavaScript. Text crosses as UTF-8 bytes. */
object Native {
    init { System.loadLibrary("emulator") }
    @JvmStatic external fun open(rom: ByteArray, savePath: ByteArray): Long
    @JvmStatic external fun openFile(path: ByteArray, savePath: ByteArray): Long
    @JvmStatic external fun dsHeader(path: ByteArray): ByteArray?
    /** Like [identify], but 4 for Game Boy Color. */
    @JvmStatic external fun kind(path: ByteArray): Int
    @JvmStatic external fun identify(path: ByteArray): Int
    @JvmStatic external fun isDs(h: Long): Boolean
    @JvmStatic external fun touch(h: Long, down: Boolean, x: Int, y: Int)
    @JvmStatic external fun blow(h: Long, frames: Int)
    @JvmStatic external fun shutLid(h: Long, frames: Int)
    @JvmStatic external fun flush(h: Long)
    @JvmStatic external fun inflate(data: ByteArray, size: Int): ByteArray?
    @JvmStatic external fun close(h: Long)
    @JvmStatic external fun reset(h: Long)
    @JvmStatic external fun fps(h: Long): Double
    @JvmStatic external fun keys(h: Long, keys: Int)
    @JvmStatic external fun frame(h: Long, sound: Boolean)
    @JvmStatic external fun size(h: Long): Int
    @JvmStatic external fun draw(h: Long, into: Bitmap)
    @JvmStatic external fun saveState(h: Long): ByteArray?
    @JvmStatic external fun loadState(h: Long, state: ByteArray): Boolean
    @JvmStatic external fun cheats(h: Long, text: ByteArray): Int
    @JvmStatic external fun unzip(zip: ByteArray): ByteArray?
    @JvmStatic external fun soundStart(h: Long, pair: Boolean): Boolean
    @JvmStatic external fun linkNew(): Long
    @JvmStatic external fun linkLoad(l: Long, side: Int, rom: ByteArray, save: ByteArray, state: ByteArray, clock: Long): Boolean
    @JvmStatic external fun linkStart(l: Long): Boolean
    @JvmStatic external fun linkFrame(l: Long, a: Int, b: Int, sound: Boolean)
    @JvmStatic external fun linkSize(l: Long, side: Int): Int
    @JvmStatic external fun linkDraw(l: Long, side: Int, into: Bitmap, down: Int)
    @JvmStatic external fun linkListen(l: Long, side: Int)
    @JvmStatic external fun linkFps(l: Long): Double
    @JvmStatic external fun linkSaves(l: Long): Int
    @JvmStatic external fun linkSaving(l: Long): Boolean
    @JvmStatic external fun linkSave(l: Long, side: Int): ByteArray?
    @JvmStatic external fun linkState(l: Long, side: Int): ByteArray?
    @JvmStatic external fun linkClose(l: Long)
    @JvmStatic external fun netNew(host: Boolean, name: ByteArray, sys: Int, sha1: ByteArray, title: ByteArray): Long
    @JvmStatic external fun netFeed(n: Long, data: ByteArray, size: Int)
    @JvmStatic external fun netTake(n: Long, out: ByteArray, ms: Int): Int
    @JvmStatic external fun netDrop(n: Long)
    @JvmStatic external fun netStatus(n: Long): Int
    @JvmStatic external fun netReason(n: Long): Int
    @JvmStatic external fun netPing(n: Long): Int
    @JvmStatic external fun netPeer(n: Long, what: Int): ByteArray
    @JvmStatic external fun netStart(n: Long, rom: ByteArray, save: ByteArray, state: ByteArray, theirs: ByteArray)
    @JvmStatic external fun netStartDs(n: Long, h: Long)
    @JvmStatic external fun netLeave(n: Long, why: Int)
    @JvmStatic external fun netFrame(n: Long, keys: Int, sound: Boolean): Int
    @JvmStatic external fun netIdle(n: Long, paused: Boolean)
    @JvmStatic external fun netLink(n: Long): Long
    @JvmStatic external fun netSide(n: Long): Int
    @JvmStatic external fun netSave(n: Long): ByteArray?
    @JvmStatic external fun netFinish(n: Long)
    @JvmStatic external fun netClose(n: Long)
    @JvmStatic external fun wireOpen(invite: ByteArray?, gateway: ByteArray, sys: Int, name: ByteArray): Long
    @JvmStatic external fun wireStatus(w: Long): Int
    @JvmStatic external fun wireDoors(w: Long): Int
    @JvmStatic external fun wireCode(w: Long): ByteArray?
    @JvmStatic external fun wireReply(w: Long, text: ByteArray): Int
    @JvmStatic external fun wireWake(w: Long)
    @JvmStatic external fun wireRun(w: Long, n: Long)
    @JvmStatic external fun wireClose(w: Long)
    @JvmStatic external fun wireRead(text: ByteArray): ByteArray?
    @JvmStatic external fun cheatPack(d: ByteArray, head: ByteArray): ByteArray
    @JvmStatic external fun bankOpen(d: ByteArray): Long
    @JvmStatic external fun bankClose(b: Long)
    @JvmStatic external fun bankAbout(b: Long): ByteArray
    @JvmStatic external fun bankGet(b: Long, box: Int, i: Int): ByteArray?
    @JvmStatic external fun bankPut(b: Long, box: Int, i: Int, m: ByteArray): Int
    @JvmStatic external fun bankTake(b: Long, box: Int, i: Int): Boolean
    @JvmStatic external fun bankTicket(b: Long, i: Int, give: Boolean): Int
    @JvmStatic external fun bankSave(b: Long, size: Int): ByteArray
    @JvmStatic external fun bankVersion(b: Long): Int
    @JvmStatic external fun bankGifts(b: Long): ByteArray
    @JvmStatic external fun bankGift(b: Long, d: ByteArray, day: Int): Int
    @JvmStatic external fun bankGiftRemove(b: Long, i: Int): Boolean
    @JvmStatic external fun bankDex(b: Long): ByteArray
    @JvmStatic external fun bankSpecies(n: Int): ByteArray
    @JvmStatic external fun bankText(m: ByteArray): ByteArray
    @JvmStatic external fun bankEvolve(m: ByteArray): ByteArray?
    @JvmStatic external fun bankConvert(m: ByteArray, game: Int, y: Int, mo: Int, d: Int): ByteArray
    @JvmStatic external fun bankFile(d: ByteArray, seed: Int, y: Int, mo: Int, day: Int): ByteArray
    @JvmStatic external fun dsIdentity(id: Int)
    @JvmStatic external fun dsUnlink(h: Long)
    @JvmStatic external fun soundStop()
    @JvmStatic external fun soundLost(): Boolean
    @JvmStatic external fun jsStart(lib: ByteArray, app: ByteArray, data: ByteArray): Boolean
    @JvmStatic external fun jsCall(function: ByteArray, args: ByteArray): ByteArray?
}
