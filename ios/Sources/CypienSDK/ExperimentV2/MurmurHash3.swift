import Foundation

/// Deterministic MurmurHash3 (32-bit, x86, seed = 0) over UTF-8 bytes and
/// `MURMUR3_32_BPS_V1` Experiment V2 bucketing.
///
/// Matches `cypien-cro-client-script/src/experimentV2/assignment.ts` bit-for-bit
/// so web, iOS, and Android assign the exact same visitor to the exact same arm.
public enum MurmurHash3 {

    /// Canonical Experiment V2 assignment algorithm identifier.
    public static let assignmentAlgorithm = "MURMUR3_32_BPS_V1"

    /// Auto-revision salt prefix used when an experiment inherits assignment lineage.
    public static let autoRevisionSaltPrefix = "~cypien-auto-v1:"

    /// Basis points denominator (0..9999).
    public static let basisPointsTotal = 10_000

    /// Computes unsigned 32-bit MurmurHash3 (seed = 0) over the UTF-8 encoding of `input`.
    public static func hash32UTF8(_ input: String) -> UInt32 {
        let bytes = Array(input.utf8)
        let length = bytes.count
        let blockCount = length / 4
        var hash: UInt32 = 0

        let c1: UInt32 = 0xcc9e2d51
        let c2: UInt32 = 0x1b873593

        for block in 0..<blockCount {
            let offset = block * 4
            var chunk = UInt32(bytes[offset])
                | (UInt32(bytes[offset + 1]) << 8)
                | (UInt32(bytes[offset + 2]) << 16)
                | (UInt32(bytes[offset + 3]) << 24)
            chunk = chunk &* c1
            chunk = rotateLeft32(chunk, by: 15)
            chunk = chunk &* c2
            hash ^= chunk
            hash = rotateLeft32(hash, by: 13)
            hash = (hash &* 5) &+ 0xe6546b64
        }

        let tailOffset = blockCount * 4
        var tail: UInt32 = 0
        switch length & 3 {
        case 3:
            tail ^= UInt32(bytes[tailOffset + 2]) << 16
            fallthrough
        case 2:
            tail ^= UInt32(bytes[tailOffset + 1]) << 8
            fallthrough
        case 1:
            tail ^= UInt32(bytes[tailOffset])
            tail = tail &* c1
            tail = rotateLeft32(tail, by: 15)
            tail = tail &* c2
            hash ^= tail
        default:
            break
        }

        hash ^= UInt32(truncatingIfNeeded: length)
        hash ^= hash >> 16
        hash = hash &* 0x85ebca6b
        hash ^= hash >> 13
        hash = hash &* 0xc2b2ae35
        hash ^= hash >> 16
        return hash
    }

    /// Returns the deterministic basis-point bucket in `[0, 9999]`.
    public static func bucketBps(_ input: String) -> Int {
        Int(hash32UTF8(input) % UInt32(basisPointsTotal))
    }

    /// Resolves inherited assignment lineage when `assignmentSalt` uses `~cypien-auto-v1:`.
    public static func resolveAssignmentLineage(
        revisionUid: String,
        assignmentSalt: String
    ) -> (revisionUid: String, assignmentSalt: String) {
        guard assignmentSalt.hasPrefix(autoRevisionSaltPrefix) else {
            return (revisionUid, assignmentSalt)
        }
        let encoded = String(assignmentSalt.dropFirst(autoRevisionSaltPrefix.count))
        guard let separatorIndex = encoded.firstIndex(of: ":") else {
            return (revisionUid, assignmentSalt)
        }
        let lineageRevision = String(encoded[..<separatorIndex])
        let lineageSalt = String(encoded[encoded.index(after: separatorIndex)...])
        guard !lineageRevision.isEmpty, !lineageSalt.isEmpty else {
            return (revisionUid, assignmentSalt)
        }
        return (lineageRevision, lineageSalt)
    }

    /// Evaluates deterministic Experiment V2 assignment matching web `assignExperimentV2`.
    public static func assign(
        experimentUid: String,
        revisionUid: String,
        assignmentSalt: String,
        visitorId: String,
        trafficAllocationBps: Int,
        arms: [ExperimentV2Arm]
    ) -> ExperimentV2BucketResult {
        guard !visitorId.isEmpty else {
            return .noIdentity
        }
        guard trafficAllocationBps > 0 else {
            let lineage = resolveAssignmentLineage(revisionUid: revisionUid, assignmentSalt: assignmentSalt)
            let hashInput = "\(experimentUid):\(lineage.revisionUid):\(lineage.assignmentSalt):\(visitorId)"
            let hash = hash32UTF8(hashInput)
            return .notEnrolled(hash: hash, bucket: Int(hash % UInt32(basisPointsTotal)))
        }

        let lineage = resolveAssignmentLineage(revisionUid: revisionUid, assignmentSalt: assignmentSalt)
        let hashInput = "\(experimentUid):\(lineage.revisionUid):\(lineage.assignmentSalt):\(visitorId)"
        let hash = hash32UTF8(hashInput)
        let bucket = Int(hash % UInt32(basisPointsTotal))

        if bucket >= trafficAllocationBps {
            return .notEnrolled(hash: hash, bucket: bucket)
        }

        let normalizedBucket = (bucket * basisPointsTotal) / trafficAllocationBps
        var cumulativeWeight = 0
        for arm in arms {
            cumulativeWeight += arm.weightBps
            if normalizedBucket < cumulativeWeight {
                return .assigned(
                    hash: hash,
                    bucket: bucket,
                    normalizedBucket: normalizedBucket,
                    arm: arm
                )
            }
        }
        return .notEnrolled(hash: hash, bucket: bucket)
    }

    @inline(__always)
    private static func rotateLeft32(_ value: UInt32, by bits: UInt32) -> UInt32 {
        (value << bits) | (value >> (32 - bits))
    }
}

/// Pure bucketing evaluation result from `MurmurHash3.assign(...)`.
public enum ExperimentV2BucketResult: Equatable {
    case noIdentity
    case notEnrolled(hash: UInt32, bucket: Int)
    case assigned(hash: UInt32, bucket: Int, normalizedBucket: Int, arm: ExperimentV2Arm)
}
