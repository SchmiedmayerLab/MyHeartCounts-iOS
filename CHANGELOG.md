<!--

This source file is part of the My Heart Counts iOS open-source project

SPDX-FileCopyrightText: 2025 Stanford University and the project authors (see CONTRIBUTORS.md)

SPDX-License-Identifier: MIT

-->

# Changelog

Notable changes to the My Heart Counts iOS app, with one section per App Store release (newest first, dated by App Store release).
Changes that haven't been released yet go into the `Next` section.
Versions before 4.0.0 belong to the previous My Heart Counts app and aren't listed here.


## Next

- Heart Health score: the overall score now appears once 3 of its 9 components have data, and shows "More data needed" below 5. Tapping the score opens a sheet that explains the calculation and suggests the easiest missing components to fill in. Mental wellbeing now counts toward the score.
- Blood glucose: the Blood Glucose tile now takes either a blood glucose reading, with the meal time, or an HbA1c value. In the UK, values are shown and entered in mmol/L and mmol/mol. Scoring always uses the units its bands are defined in.
- Data entry: all data entry sheets share one form, with a "Save to the Health App" toggle. Entries are always shared with the study, also when they aren't saved to the Health app or the app may not write to it.
- New participation statistics, personal bests and achievements in the account sheet and the Heart Health dashboard.
- UK study: the region picked during onboarding now selects the US (Stanford) or the UK (Imperial) study. The UK study has its own study definition, consent, Participant Information Sheet and privacy notice, UK demographics questions (counties, education levels, ethnic groups, postcode, and the CHI number in Scotland), NHS guidance links, and LDL in mmol/L.
- The Stanford study now shows the Stage of Change option titles instead of letters.
- Questionnaire responses submitted while offline are now kept and uploaded later.
- If the app's configuration fails to load at launch, a full-screen error now says what went wrong.
- Lower battery, memory and disk use while processing Health and SensorKit data.
- HealthKit and SensorKit data are now uploaded as FHIR Bundles that follow the My Heart Counts implementation guide, including each sample's source details. Each SensorKit batch uploads as one archive.
- All FHIR resources now record the app version and build number.
- Uploads now go through a persistent on-device queue that retries failed uploads and keeps going in the background.
- Health statistics are now computed on the device from the participant's HealthKit data and uploaded.
- More robust HealthKit upload staging: deletions that overlap a pending upload are kept, and oversized or unreadable records no longer stall an upload.
- A single failing SensorKit record no longer keeps the rest of its batch from uploading.
- Manually entered samples are now marked as user-entered.
- The account now records when the upload of historical health data completed.
- Health and SensorKit data can now go to a separate storage bucket, set per backend.
- The study definition now downloads as a zstd archive.
- Background task events can now be exported from the debug view.
- The app is now built on Grove (formerly Spezi), Firebase 13.2, and the iOS 27 SDK.
- Kitten Mode now also has giant pandas, golden retrievers and black panthers.
- The app takes about 48 MB less space on iPhone and about 55 MB less on Apple Watch.
- UK study: participants who withdrew and log back in to re-enroll now sign the consent again.
- Health records now upload as one archive per batch, including the files the Health app stores with them.
- Onboarding has a new "Important Information About the App" screen before the consent: the app does not provide medical care, and says where to get urgent help.
- UK study: the onboarding screens, the HealthKit "Learn More" text and the final welcome screen use Imperial's updated wording.
- UK study: participants read the Participant Information Sheet before the consent review questions, which now ask about the Participant Information Sheet.
- UK study: Review Consent Forms also shows the current Participant Information Sheet.
- UK study: participants who agreed to the eCoach can turn its messages (notifications and the message on the home tab) off and on again in the account sheet, without leaving the study.
- US study: participants who joined the activity coaching trial can leave it and rejoin it in the account sheet, without leaving the study. The post-trial nudges toggle only shows while they take part in the trial.
- Fixed an empty (black) screen on every launch after a logout that was cut short, for example by closing the app while it was logging out; the app now shows the onboarding again.
- UK study: the withdrawal form uses Imperial's updated withdrawal statement, and the consent and Participant Information Sheet end with their document version.
- UK study: the mental wellbeing tile lists where to get urgent help for mental health (NHS 111, Samaritans, NHS Talking Therapies, a GP).
- Disease QOL survey: the two "Select all that apply" questions now accept more than one answer.
- UK study: fixed the postcode, NHS number and CHI number in the demographics often not being saved (for example when typed quickly, pasted, or filled in with AutoFill), and saved ones showing up empty when the form is opened again.
- HealthKit data (new and historical samples, and deletions) now uploads as zip archives, like SensorKit and clinical records. Each archive holds the FHIR Bundle and a summary of the batch (sample type, number of samples, time span).
- Heart Health dashboard: blood pressure, blood glucose, HbA1c, BMI and LDL are now entered through short questionnaires, like the diet, mental wellbeing and nicotine tiles. Entered values now appear on the dashboard also when they aren't saved to the Health app.
- Heart Health dashboard: LDL and HbA1c values, including those from the Heart Risk questionnaire and those entered in earlier app versions, now come from the server's monthly health statistics, like the other measurements. A Heart Risk answer no longer shows up twice.
- Heart Health dashboard: the blood pressure, blood glucose, BMI and LDL details now list the entered values. Deleting one (swipe left) removes it from the dashboard and the Health app, e.g. to fix a mistyped value.
- Missed Tasks: a missed survey that repeats every few months, such as GAD-7 or Activity & Fitness, now stays under Missed Tasks on the Home tab until it's due again, instead of disappearing from the app the day after it was due.
- Account sheet: the Extended Info sheet (tap the My Heart Counts row five times) now shows which storage buckets the app uses, including the one Health and SensorKit data goes to.
- Older Health data: processing now pauses while 1 GB or more of it is still waiting to be uploaded, or while the phone has less than 3 GB of storage left, and continues by itself once the uploads have caught up or space is free again. Nothing is skipped.
- SensorKit: the app now continues an interrupted SensorKit upload the next time it's launched, also on battery, instead of skipping it for up to a day. In Low Power Mode, it still waits.
- The app now does less work while it launches, and leaves some of it until it's actually opened. Launches in the background, e.g. for new Health data, get to their work sooner.
- Walk and run tests: participants whose Par-Q+ answers don't clear them for physical activity are no longer offered the 12-Minute Run Test, and have to confirm before they start the Six-Minute Walk Test.
- Stats and achievements now have their own Stats tab, which replaces the medal buttons on the Home and Heart Health tabs. Its info button now opens a small sheet at the bottom of the screen.
- Stats tab: the Engagement tiles can now be tapped. They list the open and completed tasks, surveys or articles, or start an ECG or a walk / run test. Tiles for things not done yet say what to do instead of showing "0" or "—". All walk / run tests now count, not only the scheduled ones, and so do the surveys answered on the Heart Health dashboard. The counts now survive reinstalling the app.
- ECG tasks are now completed automatically once an ECG is recorded, also without opening the task in the app, and when the ECG only reaches the phone later. Without a paired Apple Watch, the app hides ECG tasks, doesn't send their reminders and doesn't offer to take an ECG, until a Watch is paired. Participants who can't record an ECG for another reason can skip the task with "I Can't Record ECGs" in its menu. Skipped tasks don't count in the participation stats. "Mark as Complete" is only offered in debug mode.
- ECGs whose symptoms the app isn't allowed to read now upload too, instead of being left out.
- Health records that come with files now upload the record's own data as another file in the same archive, instead of inside the FHIR Bundle. Health records now also state when they were downloaded, if that's known.
- SensorKit PPG batches larger than 64 MB now upload as several recordings in the same archive.
- Fixed some Health data uploading without its link to the study, when it was processed right after the app launched or right after joining the study.
- Health data is now processed again later if the app can't read whether the participant is in the study.
- SensorKit ECGs whose lead or recording frequency changes partway now upload as separate recordings.
- Surveys: tapping anywhere in the row of a number question now selects its field, and the Submit button stays below the keyboard.
- iPhone Duo: the photo at the top of an article now reaches the edge of the screen, instead of leaving a white strip below the close button.
- Walk and run tests: a test is no longer lost if the app gets closed during it. If the test is still running when the app is opened again, it continues for the time left. If it's already over, the app asks whether you finished it, and saves or discards the result. Its task is now marked as completed too.
- Walk and run tests: a test that ends without an internet connection now completes right away, instead of staying at 0:00. Its result uploads later.
- Walk and run tests: the Live Activity no longer disappears when the app is opened during a test.
- Tasks: a walk test started from the menu of always available tasks now also completes a walk test task that was already overdue.


## 4.0.7 (2026-08-08)

- Onboarding no longer requires write access to height and weight in the Health app.


## 4.0.6 (2026-08-05)

- Suggested Actions: the Home tab shows a summary of open app actions (enabling SensorKit, completing the demographics, verifying the email address, connecting health records), and tapping it lists them. The account sheet always shows the full list, including completed and hidden actions.
- Demographics: some fields are now optional, or depend on whether the participant opted in to the trial. Optional fields are suggested later through Suggested Actions.
- Connecting health records moved from the onboarding into Suggested Actions.
- New "Update Health Conditions" button in the account sheet.
- The onboarding now skips the consent if the participant already signed the current version.
- The 12-minute run test (Cooper test) now shows a VO2 max estimate.
- Fixed the LDL cholesterol scoring bands, and several content issues in the Heart Health dashboard.
- Fixed on iOS 26.5: the "Complete Demographics" sheet closed as soon as it was touched, and the "Suggested Actions" sheet reloaded unexpectedly.
- Fixed: the demographics weren't always filled in when logging back in to an existing account.
- The license information now links to the project website.


## 4.0.5 (2026-06-26)

- Fixed: "Today's Tasks" showed completed tasks from past days.
- New privacy policy links in the account sheet and on the sign-up and login screens.
- Much less on-device storage: the local Firestore cache is now limited, and the existing cache is cleared.
- Loading the study definition is more resilient: an app version that can't read the server's newer study definition falls back to the one shipped with the app, and a failed update no longer discards the one already loaded.
- New HealthKit samples are now buffered on the device before upload, so samples deleted shortly after being added are never uploaded.
- Health data is now uploaded to Cloud Storage for the backend to process, instead of being written to Firestore directly.
- Updated SpeziFirebase to 2.0.10, and all other dependencies.


## 4.0.4 (2026-04-23)

- Fixed: the app sometimes crashed on launch or in the background (Firebase update).


## 4.0.3 (2026-04-17)

- New option in the account sheet to keep receiving activity nudges after the trial.
- Fixed a SensorKit deadlock.
- Fixed: the account sheet reset when switching to another app and back.
- The app now records when the participant last used it, and their preferred measurement system.


## 4.0.2 (2026-04-05)

- The participant's app language is now saved to their account.
- FHIR observations now record the study and study revision that were active when they were collected.


## 4.0.1 (2026-03-19)

- Participants outside the US now see a "coming soon" screen, where they can join a waitlist. Signing in to the UK study is disabled for now.
- Fixed: withdrawing from the study failed.
- Logging out now shows a full-screen "Logging Out…" view, instead of briefly returning to the Home tab.
- Fixed the consent's language fallback.
- The extended debug info now opens after 5 taps instead of 3, as a sheet, and also shows the account ID.


## 4.0.0 (2026-03-09)

First release of the rebuilt My Heart Counts app.

- Onboarding: eligibility screening, account creation, an interactive consent loaded from the server, demographics, workout preferences, and the Health, SensorKit, health records and notification permissions.
- The study definition is loaded from the server and refreshed in the background. It defines the participant's scheduled tasks.
- Tasks: questionnaires, informative articles, timed walk and run tests (also on Apple Watch, and resumed if the app was closed during a test), an ECG task, and daily activity nudges with notifications.
- Heart Health dashboard: a score for each heart health metric and an overall score, charts with selectable time ranges, manual data entry, and explainers with links to learn more. BMI scoring takes ethnicity into account.
- Blood pressure and blood glucose answers in questionnaires are saved to the Health app, so they show up in the dashboard.
- HealthKit data is collected in the background, including a one-time upload of historical data, and uploaded as compressed FHIR observations.
- Optional access to health records.
- Optional SensorKit data collection (accelerometer, ambient light, ambient pressure, device usage, ECG, heart rate, on-wrist state, pedometer, PPG and wrist temperature), uploaded in the background.
- Account sheet: feedback, SensorKit status, and study withdrawal.
- English and Spanish.
- Data processing adapts to the device (fewer parallel uploads on non-Pro iPhones). On iPad, the app runs without SensorKit.
