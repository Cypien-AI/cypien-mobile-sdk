package io.cypien.sdk.experiment

/**
 * Deterministic MurmurHash3 (32-bit, x86, seed = 0) over UTF-8 bytes and
 * `MURMUR3_32_BPS_V1` Experiment V2 bucketing.
 *
 * Matches `cypien-cro-client-script/src/experimentV2/assignment.ts` and iOS
 * `MurmurHash3.swift` bit-for-bit.
 */
object MurmurHash3 {

    const val ASSIGNMENT_ALGORITHM = "MURMUR3_32_BPS_V1"
    const val AUTO_REVISION_SALT_PREFIX = "~cypien-auto-v1:"
    const val BASIS_POINTS_TOTAL = 10_000

    /**
     * Computes unsigned 32-bit MurmurHash3 (seed = 0) over UTF-8 bytes,
     * returned as a non-negative [Long] in `[0, 0xFFFFFFFF]`.
     */
    @JvmStatic
    fun hash32Utf8(input: String): Long {
        val bytes = input.toByteArray(Charsets.UTF_8)
        val length = bytes.size
        val blockCount = length / 4
        var hash = 0

        val c1 = 0xcc9e2d51.toInt()
        val c2 = 0x1b873593

        for (block in 0 until blockCount) {
            val offset = block * 4
            var chunk = (bytes[offset].toInt() and 0xff) or
                ((bytes[offset + 1].toInt() and 0xff) shl 8) or
                ((bytes[offset + 2].toInt() and 0xff) shl 16) or
                ((bytes[offset + 3].toInt() and 0xff) shl 24)
            chunk *= c1
            chunk = Integer.rotateLeft(chunk, 15)
            chunk *= c2
            hash = hash xor chunk
            hash = Integer.rotateLeft(hash, 13)
            hash = hash * 5 + 0xe6546b64.toInt()
        }

        val tailOffset = blockCount * 4
        var tail = 0
        when (length and 3) {
            3 -> {
                tail = tail xor ((bytes[tailOffset + 2].toInt() and 0xff) shl 16)
                tail = tail xor ((bytes[tailOffset + 1].toInt() and 0xff) shl 8)
                tail = tail xor (bytes[tailOffset].toInt() and 0xff)
                tail *= c1
                tail = Integer.rotateLeft(tail, 15)
                tail *= c2
                hash = hash xor tail
            }
            2 -> {
                tail = tail xor ((bytes[tailOffset + 1].toInt() and 0xff) shl 8)
                tail = tail xor (bytes[tailOffset].toInt() and 0xff)
                tail *= c1
                tail = Integer.rotateLeft(tail, 15)
                tail *= c2
                hash = hash xor tail
            }
            1 -> {
                tail = tail xor (bytes[tailOffset].toInt() and 0xff)
                tail *= c1
                tail = Integer.rotateLeft(tail, 15)
                tail *= c2
                hash = hash xor tail
            }
        }

        hash = hash xor length
        hash = hash xor (hash ushr 16)
        hash *= 0x85ebca6b.toInt()
        hash = hash xor (hash ushr 13)
        hash *= 0xc2b2ae35.toInt()
        hash = hash xor (hash ushr 16)
        return hash.toLong() and 0xFFFFFFFFL
    }

    /** Returns the deterministic basis-point bucket in `[0, 9999]`. */
    @JvmStatic
    fun bucketBps(input: String): Int = (hash32Utf8(input) % BASIS_POINTS_TOTAL.toLong()).toInt()

    /** Resolves inherited assignment lineage when `assignmentSalt` uses `~cypien-auto-v1:`. */
    @JvmStatic
    fun resolveAssignmentLineage(revisionUid: String, assignmentSalt: String): Pair<String, String> {
        if (!assignmentSalt.startsWith(AUTO_REVISION_SALT_PREFIX)) {
            return revisionUid to assignmentSalt
        }
        val encoded = assignmentSalt.substring(AUTO_REVISION_SALT_PREFIX.length)
        val separator = encoded.indexOf(':')
        if (separator <= 0 || separator == encoded.length - 1) {
            return revisionUid to assignmentSalt
        }
        return encoded.substring(0, separator) to encoded.substring(separator + 1)
    }

    /** Evaluates deterministic Experiment V2 assignment matching web `assignExperimentV2`. */
    @JvmStatic
    fun assign(
        experimentUid: String,
        revisionUid: String,
        assignmentSalt: String,
        visitorId: String,
        trafficAllocationBps: Int,
        arms: List<ExperimentV2Arm>
    ): ExperimentV2BucketResult {
        if (visitorId.isEmpty()) {
            return ExperimentV2BucketResult.NoIdentity
        }
        val (lineageRev, lineageSalt) = resolveAssignmentLineage(revisionUid, assignmentSalt)
        val hashInput = "$experimentUid:$lineageRev:$lineageSalt:$visitorId"
        val hash = hash32Utf8(hashInput)
        val bucket = (hash % BASIS_POINTS_TOTAL.toLong()).toInt()

        if (trafficAllocationBps <= 0 || bucket >= trafficAllocationBps) {
            return ExperimentV2BucketResult.NotEnrolled(hash = hash, bucket = bucket)
        }

        val normalizedBucket = ((bucket.toLong() * BASIS_POINTS_TOTAL.toLong()) / trafficAllocationBps.toLong()).toInt()
        var cumulativeWeight = 0
        for (arm in arms) {
            cumulativeWeight += arm.weightBps
            if (normalizedBucket < cumulativeWeight) {
                return ExperimentV2BucketResult.Assigned(
                    hash = hash,
                    bucket = bucket,
                    normalizedBucket = normalizedBucket,
                    arm = arm
                )
            }
        }
        return ExperimentV2BucketResult.NotEnrolled(hash = hash, bucket = bucket)
    }
}

sealed class ExperimentV2BucketResult {
    object NoIdentity : ExperimentV2BucketResult()
    data class NotEnrolled(val hash: Long, val bucket: Int) : ExperimentV2BucketResult()
    data class Assigned(
        val hash: Long,
        val bucket: Int,
        val normalizedBucket: Int,
        val arm: ExperimentV2Arm
    ) : ExperimentV2BucketResult()
}
