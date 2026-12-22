//
// This source file is part of the My Heart Counts iOS open-source project
//
// SPDX-FileCopyrightText: 2026 Stanford University
//
// SPDX-License-Identifier: MIT
//

import FHIRModelsExtensions
import Foundation
import GroveStudy
import ModelsR4


extension StudyManager {
    /// The study the participant is enrolled in right now, as every record states it; `nil` while they aren't enrolled.
    ///
    /// Read from ``studyEnrollments`` every time, which is also what decides whether health data is collected at all. So a
    /// record can't miss the study because a copy of the enrollment wasn't updated yet.
    var enrolledStudy: ConversionFacts.Study? {
        studyEnrollments.first.map { enrollment in
            ConversionFacts.Study(id: enrollment.studyId.uuidString, revision: enrollment.studyRevision)
        }
    }
}


extension ConversionFacts {
    /// The facts as they stand right now, for the records about to be converted, stating the study `studyManager` has the
    /// participant enrolled in.
    ///
    /// - throws: ``FHIRExchangeStateError/missingStudyEnrollment`` when there is none to state. Nothing may be converted then, so
    ///     that the data is delivered again.
    static func current(enrolledIn studyManager: StudyManager?) async throws -> Self {
        guard let study = await studyManager?.enrolledStudy else {
            throw FHIRExchangeStateError.missingStudyEnrollment
        }
        return try await current(stating: study)
    }
}


// MARK: FHIR Observation Metadata

extension FHIRExtensionURL {
    /// Url of a FHIR Extension containing the user's enrollment info uploading a FHIR `Observation`.
    static let mhcStudyEnrollmentInfo = try! Self( // swiftlint:disable:this force_try
        "https://myheartcounts.stanford.edu/fhir/StructureDefinition/study-enrollment"
    )
}


extension FHIRExtensionBuilderProtocol where Self == FHIRExtensionBuilder<Void> {
    /// States `study`, the study the participant is enrolled in; nothing while they aren't enrolled.
    static func mhcStudyRevision(_ study: ConversionFacts.Study?) -> Self {
        .init { resource in
            guard let study else {
                return
            }
            let extUrl = FHIRExtensionURL.mhcStudyEnrollmentInfo
            let ext = Extension(
                extension: [
                    Extension(
                        url: extUrl.appending(component: "study-id"),
                        value: .string(study.id.asFHIRStringPrimitive())
                    ),
                    Extension(
                        url: extUrl.appending(component: "study-revision"),
                        value: .integer(Int(study.revision).asFHIRIntegerPrimitive())
                    )
                ],
                url: extUrl
            )
            resource.append(extension: ext, behaviour: .replace)
        }
    }
}
