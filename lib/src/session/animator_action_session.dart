import 'dart:io';

import 'package:just_editor_core/just_editor_core.dart'
    show PackageAssetPaths, ProjectFiles;
import 'package:just_game_engine/just_game_engine.dart';

import 'animator_graph_session.dart';

/// An `.animaction.json` being edited, outside any widget: the clip it
/// plays on a slot layer, its fades, sections, events and windows — with
/// undo, the clips its source offers, and saving. Unreal's montage.
class AnimatorActionSession {
  /// A session on [initial], saved at [path] (none until the first save),
  /// its files read under [root] (the working directory when null).
  AnimatorActionSession(AnimatorAction initial, {this.path, String? root})
    : root = (root ?? Directory.current.path).replaceAll('\\', '/'),
      action = Signal(initial, debugLabel: 'animatorAction'),
      _saved = initial;

  /// The file ending of an action.
  static const String extension = AnimatorAction.extension;

  /// The action as it is now.
  final Signal<AnimatorAction> action;

  /// The clips of the action's source, as read.
  final Signal<List<String>> sourceClips = Signal(
    const [],
    debugLabel: 'actionSourceClips',
  );

  /// Their lengths in seconds, as read.
  final Signal<Map<String, double>> clipLengths = Signal(
    const {},
    debugLabel: 'actionClipLengths',
  );

  /// A word for the author: saved, or why not.
  final Signal<String?> message = Signal(null, debugLabel: 'actionMessage');

  /// Where it is saved; null until it is.
  String? path;

  /// The project root its paths are under.
  final String root;

  AnimatorAction _saved;
  final List<AnimatorAction> _undo = [], _redo = [];
  int _reads = 0;
  bool _disposed = false;

  /// Whether there is work not saved.
  bool get isDirty => !identical(_saved, action.value);

  /// Whether [undo] has something to undo.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether [redo] has something to redo.
  bool get canRedo => _redo.isNotEmpty;

  /// The file's name, for a header.
  String get fileName => path?.split('/').last ?? 'New action';

  /// Seconds the action plays, start to end at its speed; null while its
  /// clip's length is not known.
  double? get seconds {
    final a = action.value;
    final length = clipLengths.value[a.clip];
    if (length == null || length <= 0 || !(a.speed > 0)) return null;
    return length / a.speed;
  }

  /// Says [text] to the author.
  void say(String text) => message.forceSet(text);

  /// Makes [next] the action, as one step to undo.
  void apply(AnimatorAction next) {
    if (identical(next, action.value)) return;
    final before = action.value;
    _undo.add(before);
    _redo.clear();
    action.value = next;
    if (next.atlasPath != before.atlasPath) refreshClips();
  }

  /// Goes back one step.
  void undo() {
    if (_undo.isEmpty) return;
    _redo.add(action.value);
    _restore(_undo.removeLast());
  }

  /// Goes forward the step [undo] went back.
  void redo() {
    if (_redo.isEmpty) return;
    _undo.add(action.value);
    _restore(_redo.removeLast());
  }

  void _restore(AnimatorAction to) {
    final before = action.value;
    action.value = to;
    if (to.atlasPath != before.atlasPath) refreshClips();
  }

  /// Adds a section after the last, over what is left of the clip — or
  /// the clip's second half when the last runs to its end — named so no
  /// other is.
  void addSection() {
    final a = action.value;
    final last = a.sections.lastOrNull;
    final from = last == null ? 0.0 : (last.to < 1 ? last.to : 0.5);
    var name = 'section';
    for (var i = 2; a.sectionNamed(name) != null; i++) {
      name = 'section_$i';
    }
    apply(
      a.copyWith(
        sections: [
          ...a.sections,
          AnimatorActionSection(name: name, from: from),
        ],
      ),
    );
  }

  /// Puts [next] in place of the section at [index]; null takes it out —
  /// and what went on to it goes on to nothing. A new name is carried to
  /// the sections that go on to it.
  void updateSection(int index, AnimatorActionSection? next) {
    final a = action.value;
    final old = a.sections[index];
    final rename = next != null && next.name != old.name;
    apply(
      a.copyWith(
        sections: [
          for (var i = 0; i < a.sections.length; i++)
            if (i == index)
              ?next
            else if (a.sections[i].next == old.name && (next == null || rename))
              a.sections[i].copyWith(next: next?.name ?? '')
            else
              a.sections[i],
        ],
      ),
    );
  }

  /// Reads the source's clips and their lengths, away from the UI thread.
  /// A later call wins over one still reading.
  Future<void> refreshClips() async {
    final ticket = ++_reads;
    final read = await AnimatorGraphSession.readClipsOf(
      root,
      action.value.atlasPath,
    );
    if (ticket != _reads || _disposed) return;
    sourceClips.value = read.names;
    clipLengths.value = read.lengths;
  }

  /// Why the action can't be saved at [key], or null when it can.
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

  /// Saves the action to [to] (or where it already lives), whole or not
  /// at all, and returns the path. Throws a [FileSystemException], writing
  /// nothing, where it can't ([whyNotWritable]).
  Future<String> save({String? to}) async {
    final target = to ?? path;
    if (target == null) {
      throw StateError('A new action needs a path to save to.');
    }
    final why = whyNotWritable(target);
    if (why != null) throw FileSystemException(why, target);
    final current = action.value;
    await ProjectFiles.writeString(
      PackageAssetPaths.of(root).absolute(target),
      current.encode(),
    );
    path = target;
    _saved = current;
    action.forceSet(action.value);
    say('Saved ${target.split('/').last}');
    return target;
  }

  /// Opens the `.animaction.json` at [path], and starts reading its clips.
  static Future<AnimatorActionSession> open(String path, {String? root}) async {
    final base = (root ?? Directory.current.path).replaceAll('\\', '/');
    final session = AnimatorActionSession(
      AnimatorAction.parse(
        await PackageAssetPaths.of(base).file(path).readAsString(),
      ),
      path: path,
      root: base,
    );
    final readOnly = session.whyNotWritable(path);
    if (readOnly != null) session.say(readOnly);
    session.refreshClips();
    return session;
  }

  /// Lets go of the signals.
  void dispose() {
    _disposed = true;
    _reads++;
    action.dispose();
    sourceClips.dispose();
    clipLengths.dispose();
    message.dispose();
  }
}
