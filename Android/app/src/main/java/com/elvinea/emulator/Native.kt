package com.elvinea.emulator

import android.graphics.Bitmap

/** The C engine: mGBA, melonDS and the cheat library's JavaScript. Text crosses as UTF-8 bytes. */
object Native {
    init { System.loadLibrary("emulator") }
    @JvmStatic external fun open(rom: ByteArray, savePath: ByteArray): Long
    @JvmStatic external fun openFile(path: ByteArray, savePath: ByteArray): Long
    @JvmStatic external fun dsHeader(path: ByteArray): ByteArray?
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
    @JvmStatic external fun soundStart(h: Long): Boolean
    @JvmStatic external fun soundStop()
    @JvmStatic external fun soundLost(): Boolean
    @JvmStatic external fun jsStart(lib: ByteArray, app: ByteArray, data: ByteArray): Boolean
    @JvmStatic external fun jsCall(function: ByteArray, args: ByteArray): ByteArray?
}
