import Foundation

public enum PTPPropertySafety {
    public static let imageQualityPropertyCode: UInt16 = 0xD120
    /// Kesin kural: 0xD11B ve 0xD1BC kodlarina asla yazilmaz.
    public static let forbiddenWriteCodes: Set<UInt16> = [0xD11B, 0xD1BC]

    public static func isWriteForbidden(_ propertyCode: UInt16) -> Bool {
        return forbiddenWriteCodes.contains(propertyCode)
    }
}

/// R8'den gelen ham packed UINT16 degerini tasiyan tip-guvenli sarmalayici.
public struct ImageQualityValue: Equatable, Hashable, Codable, CustomStringConvertible {
    public let rawValue: UInt16

    public var highByte: UInt8 {
        return UInt8((rawValue >> 8) & 0xFF)
    }

    public var lowByte: UInt8 {
        return UInt8(rawValue & 0xFF)
    }

    public var littleEndianBytes: [UInt8] {
        return [lowByte, highByte]
    }

    public var hexString: String {
        return String(format: "0x%04X", rawValue)
    }

    public var description: String {
        return hexString
    }

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    public init?(littleEndianBytes bytes: [UInt8]) {
        guard bytes.count == 2 else {
            return nil
        }
        self.rawValue = UInt16(bytes[0]) | (UInt16(bytes[1]) << 8)
    }
}

public struct ImageQualityDescriptor: Equatable {
    public let propertyCode: UInt16
    public let current: ImageQualityValue
    public let allowedValues: Set<ImageQualityValue>
    public let orderedAllowedValues: [ImageQualityValue]
    public let isVerifiedFromHardware: Bool
}

public struct EncodedImageQualityWrite: Equatable {
    public let propertyCode: UInt16
    public let value: ImageQualityValue
    /// PTP wire order: little-endian UINT16 (2 byte).
    public let littleEndianPayload: [UInt8]
}

public enum ImageQualityCodecError: Error, Equatable {
    case forbiddenPropertyCode(UInt16)
    case invalidPropertyCode(UInt16)
    case invalidByteLength(Int)
    case remoteWriteDisabled
    case unverifiedDescriptor
    case emptyAllowlist
    case valueNotInAllowlist(UInt16)
}

public enum ImageQualityCodec {
    public static func decodeDescriptor(
        propertyCode: UInt16 = PTPPropertySafety.imageQualityPropertyCode,
        currentRaw: UInt16,
        allowedRaw: [UInt16],
        isVerifiedFromHardware: Bool
    ) -> Result<ImageQualityDescriptor, ImageQualityCodecError> {
        if PTPPropertySafety.isWriteForbidden(propertyCode) {
            return .failure(.forbiddenPropertyCode(propertyCode))
        }
        guard propertyCode == PTPPropertySafety.imageQualityPropertyCode else {
            return .failure(.invalidPropertyCode(propertyCode))
        }

        var seen = Set<ImageQualityValue>()
        var ordered: [ImageQualityValue] = []
        for raw in allowedRaw {
            let value = ImageQualityValue(rawValue: raw)
            if seen.insert(value).inserted {
                ordered.append(value)
            }
        }

        let descriptor = ImageQualityDescriptor(
            propertyCode: propertyCode,
            current: ImageQualityValue(rawValue: currentRaw),
            allowedValues: seen,
            orderedAllowedValues: ordered,
            isVerifiedFromHardware: isVerifiedFromHardware
        )
        return .success(descriptor)
    }

    public static func decodeDescriptorBytes(
        propertyCode: UInt16 = PTPPropertySafety.imageQualityPropertyCode,
        currentBytes: [UInt8],
        allowedBytes: [UInt8],
        isVerifiedFromHardware: Bool
    ) -> Result<ImageQualityDescriptor, ImageQualityCodecError> {
        guard let currentValue = ImageQualityValue(littleEndianBytes: currentBytes) else {
            return .failure(.invalidByteLength(currentBytes.count))
        }
        guard allowedBytes.count % 2 == 0 else {
            return .failure(.invalidByteLength(allowedBytes.count))
        }

        var allowedRaw: [UInt16] = []
        allowedRaw.reserveCapacity(allowedBytes.count / 2)
        var index = 0
        while index < allowedBytes.count {
            let val = UInt16(allowedBytes[index]) | (UInt16(allowedBytes[index + 1]) << 8)
            allowedRaw.append(val)
            index += 2
        }

        return decodeDescriptor(
            propertyCode: propertyCode,
            currentRaw: currentValue.rawValue,
            allowedRaw: allowedRaw,
            isVerifiedFromHardware: isVerifiedFromHardware
        )
    }

    /// ERR70 korumasi: `allowRemoteWrite` varsayilan olarak `false` kalir.
    public static func encodeWrite(
        target: ImageQualityValue,
        descriptor: ImageQualityDescriptor,
        allowRemoteWrite: Bool = false
    ) -> Result<EncodedImageQualityWrite, ImageQualityCodecError> {
        if PTPPropertySafety.isWriteForbidden(descriptor.propertyCode) {
            return .failure(.forbiddenPropertyCode(descriptor.propertyCode))
        }
        guard descriptor.propertyCode == PTPPropertySafety.imageQualityPropertyCode else {
            return .failure(.invalidPropertyCode(descriptor.propertyCode))
        }
        guard allowRemoteWrite else {
            return .failure(.remoteWriteDisabled)
        }
        guard descriptor.isVerifiedFromHardware else {
            return .failure(.unverifiedDescriptor)
        }
        guard !descriptor.allowedValues.isEmpty else {
            return .failure(.emptyAllowlist)
        }
        guard descriptor.allowedValues.contains(target) else {
            return .failure(.valueNotInAllowlist(target.rawValue))
        }

        return .success(
            EncodedImageQualityWrite(
                propertyCode: descriptor.propertyCode,
                value: target,
                littleEndianPayload: target.littleEndianBytes
            )
        )
    }

    /// Dogrulanmamis ham hex degerlerinden tahmini RAW/cRAW/JPEG etiketi uretmez.
    public static func displayLabel(for value: ImageQualityValue, verifiedMap: [UInt16: String]) -> String {
        if let label = verifiedMap[value.rawValue] {
            return label
        }
        return "Unverified (\(value.hexString))"
    }
}
