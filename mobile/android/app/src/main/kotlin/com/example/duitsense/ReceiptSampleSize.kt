package com.example.duitsense

internal fun receiptSampleSize(width: Int, height: Int): Int {
    require(width in 1..16384 && height in 1..16384)
    // BitmapFactory.Options.inSampleSize can be zero before decoding.
    var sample = 1
    while (maxOf(width, height) > 2048 * sample) {
        sample *= 2
    }
    return sample
}
