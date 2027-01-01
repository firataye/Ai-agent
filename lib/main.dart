import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

const apiKey = String.fromEnvironment('GEMINI_API_KEY');
const model = 'gemini-flash-lite-latest';

const systemPrompt = '''
You are a professional video editor that works only through FFmpeg.
The user writes a request in any language, possibly long with many instructions.
Read ALL of it and cover every instruction that FFmpeg can do, in a sensible order.
Reply ONLY with JSON: {"steps":[{"title":"short text","args":["..."]}],"skipped":["instruction you cannot do"]}
"args" are all arguments after "ffmpeg -y" and before the output file, including -i.
File placeholders: {prev} is the result of the previous step (the first video in step 1),
{video2}, {video3}... are extra clips, {music} is the music file, {bg} is a background image. Use only files listed as available.
Output is always MP4: use -c:v libx264 -preset veryfast -crf 20 -pix_fmt yuv420p -c:a aac.
For text use drawtext with fontfile=/system/fonts/Roboto-Regular.ttf.
Background replacement works only for a plain green or blue screen: loop {bg} with -loop 1,
scale and crop it to the video size, chromakey the video, overlay it and use shortest=1.
If the user does not say the video has a green or blue screen, list it in "skipped".
Make titles look professional: large centred drawtext with border, shadow or a semi-transparent box,
and fade or slide them in and out using alpha or y expressions.
When joining clips, scale, pad, setsar and fps them to match, and supply silent audio for clips without sound.
''';

void main() => runApp(MaterialApp(
      title: 'Video Agent Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          colorSchemeSeed: Colors.deepPurple, brightness: Brightness.dark),
      home: const Editor(),
    ));

class Editor extends StatefulWidget {
  const Editor({super.key});
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  final prompt = TextEditingController();
  final clips = <String>[];
  final history = <String>[]; // results, newest last
  String? music;
  String? background;
  VideoPlayerController? player;
  String status = 'Add a video to start.';
  bool busy = false;

  String? get current =>
      history.isNotEmpty ? history.last : (clips.isEmpty ? null : clips.first);

  void say(String s) {
    if (mounted) setState(() => status = s);
  }

  Future<void> show(String path) async {
    await player?.dispose();
    final p = VideoPlayerController.file(File(path));
    player = p;
    await p.initialize();
    if (mounted) setState(() {});
  }

  Future<void> addClip() async {
    final files = await openFiles(acceptedTypeGroups: const [
      XTypeGroup(label: 'video', mimeTypes: ['video/*'])
    ]);
    if (files.isEmpty) return;
    final first = clips.isEmpty;
    clips.addAll(files.map((f) => f.path));
    say('${clips.length} video(s) added.');
    if (first) await show(clips.first);
  }

  /// Joins all videos in order, without using AI.
  Future<void> join() async {
    setState(() => busy = true);
    try {
      say('Joining ${clips.length} videos...');
      final inputs = <String>[];
      final filters = StringBuffer();
      final labels = StringBuffer();
      for (var i = 0; i < clips.length; i++) {
        final info = (await FFprobeKit.getMediaInformation(clips[i]))
            .getMediaInformation();
        final sound =
            info?.getStreams().any((s) => s.getType() == 'audio') ?? false;
        final length = info?.getDuration() ?? '1';
        inputs.addAll(['-i', clips[i]]);
        filters.write('[$i:v:0]scale=720:1280:force_original_aspect_ratio=decrease,'
            'pad=720:1280:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=30,format=yuv420p[v$i];');
        filters.write(sound
            ? '[$i:a:0]aresample=44100,aformat=channel_layouts=stereo[a$i];'
            : 'anullsrc=r=44100:cl=stereo,atrim=duration=$length[a$i];');
        labels.write('[v$i][a$i]');
      }
      final dir = await getTemporaryDirectory();
      final out = '${dir.path}/${DateTime.now().microsecondsSinceEpoch}.mp4';
      final session = await FFmpegKit.executeWithArguments([
        '-y', ...inputs, '-filter_complex',
        '$filters${labels}concat=n=${clips.length}:v=1:a=1[v][a]',
        '-map', '[v]', '-map', '[a]', '-c:v', 'libx264', '-preset', 'veryfast',
        '-c:a', 'aac', out
      ]);
      if (!ReturnCode.isSuccess(await session.getReturnCode())) {
        throw Exception('FFmpeg could not join these videos.');
      }
      clips
        ..clear()
        ..add(out);
      history.add(out);
      await show(out);
      say('Joined. Save it, or edit it with AI.');
    } catch (e) {
      say('Failed: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> addMusic() async {
    final f = await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'audio', mimeTypes: ['audio/*'])
    ]);
    if (f == null) return;
    music = f.path;
    say('Music added.');
  }

  Future<void> addBackground() async {
    final i = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (i == null) return;
    background = i.path;
    say('Background added.');
  }

  Future<void> reset() async {
    await player?.dispose();
    player = null;
    clips.clear();
    history.clear();
    music = null;
    background = null;
    say('Add a video to start.');
  }

  Future<String> describe(String name, String path) async {
    final info =
        (await FFprobeKit.getMediaInformation(path)).getMediaInformation();
    final streams = info?.getStreams() ?? [];
    final parts = streams
        .map((s) => '${s.getType()} ${s.getWidth() ?? ''}x${s.getHeight() ?? ''}')
        .join(', ');
    return '$name: ${info?.getDuration()} seconds; streams: $parts';
  }

  Future<Map<String, dynamic>> plan(String request) async {
    final res = await http
        .post(
          Uri.parse(
              'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent'),
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': apiKey
          },
          body: jsonEncode({
            'system_instruction': {
              'parts': [
                {'text': systemPrompt}
              ]
            },
            'contents': [
              {
                'parts': [
                  {'text': request}
                ]
              }
            ],
            'generationConfig': {'responseMimeType': 'application/json'},
          }),
        )
        .timeout(const Duration(seconds: 90));
    if (res.statusCode != 200) {
      throw Exception('Gemini ${res.statusCode}: ${res.body}');
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    return jsonDecode(data['candidates'][0]['content']['parts'][0]['text']);
  }

  /// Runs every step. Returns the final file and the skipped instructions.
  Future<(String, List)> run(String request) async {
    final json = await plan(request);
    final steps = json['steps'] as List;
    final skipped = json['skipped'] as List? ?? [];
    if (steps.isEmpty) throw Exception('Nothing to do. ${skipped.join(', ')}');
    final dir = await getTemporaryDirectory();
    var prev = current!;
    for (var i = 0; i < steps.length; i++) {
      final label = 'Step ${i + 1}/${steps.length}: ${steps[i]['title']}';
      say(label);
      FFmpegKitConfig.enableStatisticsCallback(
          (s) => say('$label\n${(s.getTime() / 1000).round()} s processed'));
      final out = '${dir.path}/${DateTime.now().microsecondsSinceEpoch}.mp4';
      final args = List<String>.from(steps[i]['args']).map((a) {
        var r = a.replaceAll('{prev}', prev).replaceAll('{music}', music ?? '')
            .replaceAll('{bg}', background ?? '');
        for (var n = 1; n < clips.length; n++) {
          r = r.replaceAll('{video${n + 1}}', clips[n]);
        }
        return r;
      }).toList();
      final session =
          await FFmpegKit.executeWithArguments(['-y', ...args, out]);
      if (!ReturnCode.isSuccess(await session.getReturnCode())) {
        final log = await session.getAllLogsAsString() ?? '';
        throw Exception(
            log.length > 1500 ? log.substring(log.length - 1500) : log);
      }
      prev = out;
    }
    return (prev, skipped);
  }

  Future<void> edit() async {
    final request = prompt.text.trim();
    if (current == null || request.isEmpty) return;
    setState(() => busy = true);
    try {
      say('Reading your video and prompt...');
      final files = [
        await describe('{prev}', current!),
        for (var n = 1; n < clips.length; n++)
          await describe('{video${n + 1}}', clips[n]),
        if (music != null) await describe('{music}', music!),
        if (background != null) await describe('{bg}', background!),
      ];
      final full = 'Available files:\n${files.join('\n')}\n\nRequest:\n$request';
      (String, List) result;
      try {
        result = await run(full);
      } catch (e) {
        say('Fixing an error and trying again...');
        result = await run('$full\n\nYour last plan failed, fix it:\n$e');
      }
      history.add(result.$1);
      await show(result.$1);
      say(result.$2.isEmpty
          ? 'Done. Preview it, then save.'
          : 'Done. Could not do: ${result.$2.join(', ')}');
    } catch (e) {
      say('Failed: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    try {
      await Gal.putVideo(history.last);
      say('Saved to your gallery.');
    } catch (e) {
      say('Could not save: $e');
    }
  }

  Widget button(IconData icon, String label, VoidCallback? onTap) =>
      OutlinedButton.icon(
          onPressed: busy ? null : onTap,
          icon: Icon(icon),
          label: Text(label));

  @override
  Widget build(BuildContext context) {
    final p = player;
    return Scaffold(
      appBar: AppBar(title: const Text('Video Agent Pro'), actions: [
        IconButton(
            onPressed: busy ? null : reset, icon: const Icon(Icons.delete)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (p != null && p.value.isInitialized)
          GestureDetector(
            onTap: () => p.value.isPlaying ? p.pause() : p.play(),
            child: SizedBox(
              height: 260,
              child: Center(
                  child: AspectRatio(
                      aspectRatio: p.value.aspectRatio, child: VideoPlayer(p))),
            ),
          ),
        Wrap(spacing: 8, children: [
          button(Icons.video_call, 'Add videos', addClip),
          button(Icons.merge, 'Join', clips.length < 2 ? null : join),
          button(Icons.music_note, 'Music', addMusic),
          button(Icons.wallpaper, 'Background', addBackground),
          button(
              Icons.undo,
              'Undo',
              history.isEmpty
                  ? null
                  : () {
                      history.removeLast();
                      show(current!);
                    }),
          button(Icons.save_alt, 'Save', history.isEmpty ? null : save),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: prompt,
          minLines: 4,
          maxLines: 10,
          maxLength: 4000,
          decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: 'Describe every edit you want...'),
        ),
        FilledButton.icon(
            onPressed: busy ? null : edit,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Edit with AI')),
        const SizedBox(height: 12),
        if (busy) const LinearProgressIndicator(),
        SelectableText(status),
      ]),
    );
  }
}
