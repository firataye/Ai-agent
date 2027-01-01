# Video Agent Pro

An AI video editor for Android. Add a video, describe the edits in your own words, and Gemini turns your request into FFmpeg steps that run on your phone.

## Repository structure

Before the first build you upload only two files:

```
your-repo/
├── .github/
│   └── workflows/
│       └── build.yml
└── video_agent_pro.zip
```

After the first build the zip is unpacked and removed, so every file can be edited on GitHub:

```
your-repo/
├── .github/
│   └── workflows/
│       └── build.yml      builds the APK
├── lib/
│   └── main.dart          the whole app: screen, Gemini, FFmpeg
├── .gitignore             files Git must not save
├── README.md              this guide
└── pubspec.yaml           app version and packages
```

The `android/` folder is created during each build and is not saved in the repository.

## Setup

1. Create a **private** repository on GitHub.
2. Choose **Add file > Create new file**, name it `.github/workflows/build.yml`, paste the workflow and commit.
3. Choose **Add file > Upload files**, upload `video_agent_pro.zip` without unzipping it, and commit.
4. Open **Settings > Secrets and variables > Actions > New repository secret**. Name it `GEMINI_API_KEY` and paste your key from Google AI Studio.
5. Open **Actions > Build APK > Run workflow**. A run that started before you added the secret has no key, so run it again.

## Install the app

1. Open the finished green run.
2. Under **Artifacts**, download `video-agent-apk`.
3. Unzip the download. Inside is `app-release.apk`.
4. Tap it and allow installing from this source.

Each build is signed with a new debug key, so uninstall the old version before installing a new one.

## Edit the code

Open a file such as `lib/main.dart`, tap the pencil icon, make your change and commit. A new build starts automatically.

- Change the AI model: edit `const model`.
- Change how the AI behaves: edit `systemPrompt`.
- Change colours: edit `colorSchemeSeed`.

To replace the whole project, upload a new zip with the same name. Its files overwrite yours.

## Using the app

Tap **Add videos** (tap **Join** to combine several), optionally add **Music**, write your request (up to 4000 characters) and tap **Edit with AI**. Preview the result, then **Undo** or **Save**.

Examples: cut the first 3 seconds, make it 9:16, brighten the colours, add a title, fade out, join two clips.

## Limits

It does only what FFmpeg can do. It cannot remove objects or backgrounds, or create automatic subtitles. Gemini's free tier has daily limits.

## Privacy

Your key is built into the APK, so do not share the APK. Your request and basic video details are sent to Gemini. The video itself stays on your phone.
