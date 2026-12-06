// SPDX-License-Identifier: GPL-3.0-or-later
package app.booboard.keyboard.bridge

import app.booboard.keyboard.packs.InstalledPack
import app.booboard.keyboard.packs.OfferStatus
import app.booboard.keyboard.packs.PackCheck
import app.booboard.keyboard.packs.PackManifest
import app.booboard.keyboard.packs.PackOffer

internal fun PackCheck.toMessage() = PackCheckMessage(
    id = id,
    manifestOk = manifestOk,
    missingFiles = missingFiles.toLong(),
    damagedFiles = damagedFiles.toLong(),
)

internal fun PackOffer.toMessage() = PackOfferMessage(
    id = id,
    name = name,
    sizeBytes = sizeBytes,
    status = when (status) {
        OfferStatus.NOT_REQUESTED -> PackOfferStatusMessage.NOT_REQUESTED
        OfferStatus.WAITING_FOR_NETWORK -> PackOfferStatusMessage.WAITING_FOR_NETWORK
        OfferStatus.DOWNLOADING -> PackOfferStatusMessage.DOWNLOADING
        OfferStatus.INSTALLING -> PackOfferStatusMessage.INSTALLING
        OfferStatus.FAILED -> PackOfferStatusMessage.FAILED
        OfferStatus.READY -> PackOfferStatusMessage.READY
    },
)

/**
 * The Dart-side kind of a manifest kind string. [PackManifest.parse] refuses every other kind, so an installed pack
 * never has an unknown one; if one ever reaches here it is a bug and fails loudly instead of showing up as a
 * translation pack.
 */
internal fun packKindMessage(kind: String): PackKind = when (kind) {
    PackManifest.KIND_VOICE -> PackKind.VOICE
    PackManifest.KIND_TRANSLATION -> PackKind.TRANSLATION
    PackManifest.KIND_DICTIONARY -> PackKind.DICTIONARY
    PackManifest.KIND_WRITER -> PackKind.WRITER
    else -> throw IllegalArgumentException("unknown pack kind")
}

internal fun InstalledPack.toMessage() = PackInfoMessage(
    id = manifest.id,
    kind = packKindMessage(manifest.kind),
    name = manifest.name,
    version = manifest.version.toLong(),
    languages = manifest.languages,
    sizeBytes = sizeBytes,
    engine = manifest.engine,
    license = manifest.license,
)
