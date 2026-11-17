// Bridge between Monaco and the native app (EditorController.swift).
(function () {
  'use strict';

  function post(msg) {
    try { window.webkit.messageHandlers.bridge.postMessage(msg); } catch (e) { /* plain browser */ }
  }

  window.addEventListener('error', function (e) {
    post({ type: 'log', message: String(e.message) + ' @' + e.filename + ':' + e.lineno });
  });

  self.MonacoEnvironment = {
    getWorker: function () {
      return new Worker('vs/pyeditor-editor-worker.js');
    }
  };

  require(['vs/editor/editor.main'], function () {
    const prefersDark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;

    monaco.editor.defineTheme('pyeditor-light', {
      base: 'vs', inherit: true, rules: [],
      colors: {
        'editor.background': '#FFFFFF',
        'editorLineNumber.foreground': '#A0A0A8',
        'editorLineNumber.activeForeground': '#3C3C43',
        'editor.lineHighlightBackground': '#F4F6FA',
        'editorIndentGuide.background1': '#ECECEC'
      }
    });
    monaco.editor.defineTheme('pyeditor-dark', {
      base: 'vs-dark', inherit: true, rules: [],
      colors: {
        'editor.background': '#1E1E1E',
        'editorLineNumber.foreground': '#6E6E73',
        'editorLineNumber.activeForeground': '#D0D0D5',
        'editor.lineHighlightBackground': '#2A2A2E',
        'editorIndentGuide.background1': '#333336'
      }
    });

    const editor = monaco.editor.create(document.getElementById('editor'), {
      value: '',
      language: 'python',
      theme: prefersDark ? 'pyeditor-dark' : 'pyeditor-light',
      automaticLayout: true,
      fontFamily: 'ui-monospace, "SF Mono", Menlo, monospace',
      fontSize: 13,
      lineHeight: 0,
      tabSize: 4,
      insertSpaces: true,
      detectIndentation: true,
      minimap: { enabled: false },
      scrollBeyondLastLine: false,
      renderWhitespace: 'selection',
      bracketPairColorization: { enabled: true },
      guides: { indentation: true, bracketPairs: false },
      smoothScrolling: true,
      cursorSmoothCaretAnimation: 'on',
      fixedOverflowWidgets: true,
      padding: { top: 8 },
      rulers: [],
      wordBasedSuggestions: 'currentDocument',
      unicodeHighlight: { ambiguousCharacters: false },
      contextmenu: true,
      glyphMargin: true,
      lineNumbersMinChars: 3,
      hideCursorInOverviewRuler: true,
      overviewRulerBorder: false,
      scrollbar: { verticalScrollbarSize: 11, horizontalScrollbarSize: 11, useShadows: false }
    });

    function reportIndent() {
      const o = editor.getModel().getOptions();
      post({ type: 'indent', spaces: o.insertSpaces, size: o.tabSize });
    }
    editor.getModel().onDidChangeOptions(reportIndent);

    let savedVersion = editor.getModel().getAlternativeVersionId();
    let lastDirty = false;

    function reportDirty() {
      const dirty = editor.getModel().getAlternativeVersionId() !== savedVersion;
      if (dirty !== lastDirty) {
        lastDirty = dirty;
        post({ type: 'dirty', dirty: dirty });
      }
    }

    editor.onDidChangeModelContent(reportDirty);

    // ---- Breakpoints (glyph margin / line numbers) -------------------------
    const bpCollection = editor.createDecorationsCollection();
    const hoverCollection = editor.createDecorationsCollection();
    const execCollection = editor.createDecorationsCollection();
    let lastBpKey = '';

    function bpOptions() {
      return {
        isWholeLine: true,
        glyphMarginClassName: 'pye-bp',
        glyphMarginHoverMessage: { value: 'Breakpoint (click to remove)' },
        stickiness: monaco.editor.TrackedRangeStickiness.NeverGrowsWhenTypingAtEdges
      };
    }

    function breakpointLines() {
      const set = new Set(bpCollection.getRanges().map(function (r) { return r.startLineNumber; }));
      return Array.from(set).sort(function (a, b) { return a - b; });
    }

    function setBreakpointLines(lines, notify) {
      const max = editor.getModel().getLineCount();
      bpCollection.set(lines.filter(function (l) { return l >= 1 && l <= max; }).map(function (l) {
        return { range: new monaco.Range(l, 1, l, 1), options: bpOptions() };
      }));
      if (notify !== false) reportBreakpoints();
    }

    function reportBreakpoints() {
      const lines = breakpointLines();
      const key = lines.join(',');
      if (key !== lastBpKey) {
        lastBpKey = key;
        post({ type: 'breakpoints', lines: lines });
        if (execLine) setExecutionLine(execLine, execKind);
      }
    }

    function toggleBreakpoint(line) {
      const lines = breakpointLines();
      const i = lines.indexOf(line);
      if (i >= 0) lines.splice(i, 1); else lines.push(line);
      setBreakpointLines(lines);
    }

    const T = monaco.editor.MouseTargetType;
    editor.onMouseDown(function (e) {
      if (!e.target.position) return;
      if (e.target.type === T.GUTTER_GLYPH_MARGIN || e.target.type === T.GUTTER_LINE_NUMBERS) {
        toggleBreakpoint(e.target.position.lineNumber);
      }
    });
    editor.onMouseMove(function (e) {
      const t = e.target;
      if (t.position && (t.type === T.GUTTER_GLYPH_MARGIN || t.type === T.GUTTER_LINE_NUMBERS)) {
        const l = t.position.lineNumber;
        hoverCollection.set([{ range: new monaco.Range(l, 1, l, 1), options: { glyphMarginClassName: 'pye-bp-hover' } }]);
      } else {
        hoverCollection.clear();
      }
    });
    editor.onMouseLeave(function () { hoverCollection.clear(); });
    // Breakpoints move with their lines; merged lines collapse into one.
    editor.onDidChangeModelContent(function () {
      setBreakpointLines(breakpointLines());
    });

    // ---- Execution line (paused here / selected frame / exception) ---------
    let execLine = 0, execKind = 'current';
    function setExecutionLine(line, kind) {
      execLine = line || 0; execKind = kind || 'current';
      if (!line) { execCollection.clear(); return; }
      const cls = { current: 'pye-exec-line', frame: 'pye-frame-line', exception: 'pye-exc-line' }[kind] || 'pye-exec-line';
      let glyph = kind === 'exception' ? 'pye-exc-arrow' : (kind === 'frame' ? 'pye-frame-arrow' : 'pye-exec-arrow');
      // A breakpoint on the same line stays visible under the arrow.
      if (breakpointLines().indexOf(line) >= 0) glyph += ' pye-has-bp';
      execCollection.set([{
        range: new monaco.Range(line, 1, line, 1),
        options: { isWholeLine: true, className: cls, glyphMarginClassName: glyph,
                   overviewRuler: { color: kind === 'exception' ? '#E5484D' : '#F5C400', position: monaco.editor.OverviewRulerLane.Full } }
      }]);
      editor.revealLineInCenterIfOutsideViewport(line);
    }
    editor.onDidChangeCursorPosition(function (e) {
      post({ type: 'cursor', line: e.position.lineNumber, col: e.position.column });
    });

    window.editorAPI = {
      setText: function (text) {
        const model = editor.getModel();
        execCollection.clear();
        bpCollection.clear();
        lastBpKey = '';              // a new document: no stale "[]" report
        model.setValue(text);
        model.pushStackElement();
        savedVersion = model.getAlternativeVersionId();
        lastDirty = false;
        post({ type: 'dirty', dirty: false });
        editor.setPosition({ lineNumber: 1, column: 1 });
        editor.revealLine(1);
        reportIndent();
        editor.focus();
      },
      snapshot: function () {
        const model = editor.getModel();
        return { text: model.getValue(), version: model.getAlternativeVersionId() };
      },
      markSaved: function (version) {
        savedVersion = version;
        reportDirty();
      },
      setTheme: function (dark) {
        monaco.editor.setTheme(dark ? 'pyeditor-dark' : 'pyeditor-light');
        document.body.classList.toggle('dark', !!dark);
      },
      setBreakpoints: function (lines) { lastBpKey = (lines || []).slice().sort(function (a, b) { return a - b; }).join(','); setBreakpointLines(lines || [], false); },
      getBreakpoints: function () { return breakpointLines(); },
      toggleBreakpointAtCursor: function () { toggleBreakpoint(editor.getPosition().lineNumber); },
      clearBreakpoints: function () { setBreakpointLines([]); },
      setExecutionLine: function (line, kind) { setExecutionLine(line, kind); },
      setReadOnly: function (ro) { editor.updateOptions({ readOnly: !!ro, readOnlyMessage: { value: 'Editing is disabled while debugging. Stop the debugger to edit.' } }); },
      setFontSize: function (size) {
        editor.updateOptions({ fontSize: size });
      },
      focus: function () { editor.focus(); },
      trigger: function (action) { editor.focus(); editor.trigger('menu', action, null); },
      revealLine: function (line, column) {
        editor.revealLineInCenter(line);
        editor.setPosition({ lineNumber: line, column: column || 1 });
        editor.focus();
      }
    };

    post({ type: 'ready' });
  });
})();
