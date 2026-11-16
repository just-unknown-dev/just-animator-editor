import 'dart:io';

import 'package:just_editor_core/just_editor_core.dart'
    show PackageAssetPaths, ProjectFiles;
import 'package:just_game_engine/just_game_engine.dart';

import 'animator_graph_session.dart';

/// An `.animoverride.json` being edited, outside any widget: the graph it
/// borrows the logic of, which of that graph's clips it plays others in
/// place of, and where those others come from — with undo, and saving.
/// Unity's Animator Override Controller.
class AnimatorOverrideSetSession {
  /// A session on [initial], saved at [path] (none until the first save),
  /// its files read under [root] (the working directory when null).
  AnimatorOverrideSetSession(
    AnimatorOverrideSet initial, {
    this.path,
    String? root,
  }) : root = (root ?? Directory.current.path).replaceAll('\\', '/'),
       set = Signal(initial, debugLabel: 'overrideSet'),
       _saved = initial;

  /// The file ending of an override set.
  static const String extension = AnimatorOverrideSet.extension;

  /// The set as it is now.
  final Signal<AnimatorOverrideSet> set;

  /// The graph [set] names, as read; null before it is, or when it can't
  /// be.
  final Signal<AnimatorGraph?> base = Signal(null, debugLabel: 'overrideBase');

  /// The clips of the set's source (its atlas or model; the graph's when
  /// it names none), as read.
  final Signal<List<String>> sourceClips = Signal(
    const [],
    debugLabel: 'overrideSourceClips',
  );

  /// A word for the author: saved, or why not.
  final Signal<String?> message = Signal(null, debugLabel: 'overrideMessage');

  /// Where it is saved; null until it is.
  String? path;

  /// The project root its paths are under.
  final String root;

  AnimatorOverrideSet _saved;
  final List<AnimatorOverrideSet> _undo = [], _redo = [];
  int _reads = 0;

  /// Whether there is work not saved.
  bool get isDirty => !identical(_saved, set.value);

  /// Whether [undo] has something to undo.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether [redo] has something to redo.
  bool get canRedo => _redo.isNotEmpty;

  /// The file's name, for a header.
  String get fileName => path?.split('/').last ?? 'New override set';

  /// Says [text] to the author.
  void say(String text) => message.forceSet(text);

  /// Makes [next] the set, as one step to undo.
  void apply(AnimatorOverrideSet next) {
    if (identical(next, set.value)) return;
    final before = set.value;
    _undo.add(before);
    _redo.clear();
    set.value = next;
    if (next.graphPath != before.graphPath ||
        next.atlasPath != before.atlasPath ||
        next.modelPath != before.modelPath) {
      refresh();
    }
  }

  /// Goes back one step.
  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(set.value);
    _restore(_undo.removeLast());
  }

  /// Goes forward the step [undo] went back.
  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(set.value);
    _restore(_redo.removeLast());
  }

  void _restore(AnimatorOverrideSet to) {
    final before = set.value;
    set.value = to;
    if (to.graphPath != before.graphPath ||
        to.atlasPath != before.atlasPath ||
        to.modelPath != before.modelPath) {
      refresh();
    }
  }

  /// Plays [to] in place of the graph's clip [from]; an empty [to] plays
  /// the graph's own again.
  void setClip(String from, String to) {
    final clips = {...set.value.clips};
    if (to.trim().isEmpty || to.trim() == from) {
      if (!clips.containsKey(from)) return;
      clips.remove(from);
    } else {
      if (clips[from] == to.trim()) return;
      clips[from] = to.trim();
    }
    apply(set.value.copyWith(clips: clips));
  }

  /// Borrows the graph at [graphPath]'s logic.
  void setGraph(String graphPath) =>
      apply(set.value.copyWith(graphPath: graphPath.trim()));

  /// Takes the clips from [source]: a 3-D model (`.glb`, `.gltf`) or an
  /// atlas — whichever it is, the other is cleared.
  void setSource(String source) {
    final s = source.trim();
    final model = _isModel(s);
    apply(
      set.value.copyWith(atlasPath: model ? '' : s, modelPath: model ? s : ''),
    );
  }

  static bool _isModel(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.glb') || lower.endsWith('.gltf');
  }

  /// Where the clips come from: the set's model or atlas, else the
  /// graph's own source.
  String get source {
    final s = set.value;
    if (s.modelPath.isNotEmpty) return s.modelPath;
    if (s.atlasPath.isNotEmpty) return s.atlasPath;
    return base.value?.atlasPath ?? '';
  }

  /// Every clip the graph plays, in every layer and blend tree, sorted.
  List<String> get graphClips => (base.value?.clips.toList() ?? [])..sort();

  /// The graph with the set's clips in place, playing from [source]: what
  /// an animator naming the set runs — for a preview. Null before the
  /// graph is read.
  AnimatorGraph? get applied {
    final g = base.value;
    if (g == null) return null;
    return set.value.applyTo(g).copyWith(atlasPath: source);
  }

  /// Reads the graph the set names, then its source's clips, away from
  /// the UI thread. A later call wins over one still reading.
  Future<void> refresh() async {
    final ticket = ++_reads;
    final graphPath = set.value.graphPath.trim();
    AnimatorGraph? graph;
    if (graphPath.isNotEmpty) {
      try {
        graph = AnimatorGraph.parse(
          await PackageAssetPaths.of(root).file(graphPath).readAsString(),
        );
      } catch (_) {
        graph = null;
      }
    }
    if (ticket != _reads || _disposed) return;
    base.value = graph;
    final read = await AnimatorGraphSession.readClipsOf(root, source);
    if (ticket != _reads || _disposed) return;
    sourceClips.value = read.names;
  }

  /// Why the set can't be saved at [key], or null when it can.
  String? whyNotWritable(String key) {
    if (!ProjectFiles.isContained(key)) {
      return '$key is outside the project, so the animator does not write '
          'it: copy it into the project to change it.';
    }
    if (!PackageAssetPaths.of(root).isWritable(key)) {
      return "$key is in pub's shared cache, which is read-only: copy it "
          'into the project to change it.';
    }
    return null;
  }

  /// Saves the set to [to] (or where it already lives), whole or not at
  /// all, and returns the path. Throws a [FileSystemException], writing
  /// nothing, where it can't ([whyNotWritable]).
  Future<String> save({String? to}) async {
    final target = to ?? path;
    if (target == null) {
      throw StateError('A new override set needs a path to save to.');
    }
    final why = whyNotWritable(target);
    if (why != null) throw FileSystemException(why, target);
    final current = set.value;
    await ProjectFiles.writeString(
      PackageAssetPaths.of(root).absolute(target),
      current.encode(),
    );
    path = target;
    _saved = current;
    set.forceSet(set.value);
    say('Saved ${target.split('/').last}');
    return target;
  }

  /// Opens the `.animoverride.json` at [path], and starts reading its graph
  /// and clips.
  static Future<AnimatorOverrideSetSession> open(
    String path, {
    String? root,
  }) async {
    final base = (root ?? Directory.current.path).replaceAll('\\', '/');
    final session = AnimatorOverrideSetSession(
      AnimatorOverrideSet.parse(
        await PackageAssetPaths.of(base).file(path).readAsString(),
      ),
      path: path,
      root: base,
    );
    final readOnly = session.whyNotWritable(path);
    if (readOnly != null) session.say(readOnly);
    session.refresh();
    return session;
  }

  bool _disposed = false;

  /// Lets go of the signals.
  void dispose() {
    _disposed = true;
    _reads++;
    set.dispose();
    base.dispose();
    sourceClips.dispose();
    message.dispose();
  }
}
