// Bridge between Monaco and the native app (EditorController.swift).
//
// One Monaco model per tab ("document", identified by the id Swift gives
// it). Each document keeps its own undo history, view state (caret/scroll),
// saved-version marker, breakpoints and execution-line decorations.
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
      return new Worker('vs/egepy-editor-worker.js');
    }
  };

  require(['vs/editor/editor.main'], function () {
    const prefersDark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;

    monaco.editor.defineTheme('egepy-light', {
      base: 'vs', inherit: true, rules: [],
      colors: {
        'editor.background': '#FFFFFF',
        'editorLineNumber.foreground': '#A0A0A8',
        'editorLineNumber.activeForeground': '#3C3C43',
        'editor.lineHighlightBackground': '#F4F6FA',
        'editorIndentGuide.background1': '#ECECEC'
      }
    });
    monaco.editor.defineTheme('egepy-dark', {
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
      model: null,
      theme: prefersDark ? 'egepy-dark' : 'egepy-light',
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
      wordBasedSuggestions: 'off',            // jedi provides completions
      quickSuggestions: { other: true, comments: false, strings: false },
      suggest: { showWords: false, preview: true },
      hover: { delay: 350 },
      parameterHints: { enabled: true, cycle: true },
      unicodeHighlight: { ambiguousCharacters: false },
      contextmenu: true,
      glyphMargin: true,
      lineNumbersMinChars: 3,
      hideCursorInOverviewRuler: true,
      overviewRulerBorder: false,
      scrollbar: { verticalScrollbarSize: 11, horizontalScrollbarSize: 11, useShadows: false }
    });

    // ---- Documents ------------------------------------------------------------
    const docs = new Map();          // id -> doc
    let activeId = null;
    let debugReadOnly = false;

    function active() { return activeId ? docs.get(activeId) : null; }
    function docOf(model) {
      for (const d of docs.values()) if (d.model === model) return d;
      return null;
    }

    function reportIndent() {
      const d = active();
      if (!d) return;
      const o = d.model.getOptions();
      post({ type: 'indent', spaces: o.insertSpaces, size: o.tabSize });
    }

    function reportDirty(d) {
      const dirty = d.model.getAlternativeVersionId() !== d.savedVersion;
      if (dirty !== d.lastDirty) {
        d.lastDirty = dirty;
        post({ type: 'dirty', id: d.id, dirty: dirty });
      }
    }

    function applyReadOnly() {
      const d = active();
      const lib = !!(d && d.readOnly);
      editor.updateOptions({
        readOnly: lib || debugReadOnly,
        readOnlyMessage: { value: lib ? 'This file belongs to Python or an installed package and is read-only.'
                                      : 'Editing is disabled while debugging. Stop the debugger to edit.' }
      });
    }

    function uriFor(id, path) {
      return path ? monaco.Uri.file(path) : monaco.Uri.parse('inmemory://egepy/' + id + '.py');
    }

    function openDoc(id, text, path, breakpoints, readOnly, dirty) {
      if (docs.has(id)) closeDoc(id);
      const uri = uriFor(id, path);
      const stale = monaco.editor.getModel(uri);       // e.g. a hidden go-to-definition model
      if (stale && !docOf(stale)) stale.dispose();
      const model = monaco.editor.createModel(text, 'python', uri);
      model.pushStackElement();
      const d = { id: id, model: model, path: path || null, readOnly: !!readOnly,
                  savedVersion: dirty ? -1 : model.getAlternativeVersionId(), lastDirty: false,
                  bpIds: [], execIds: [], lastBpKey: '', viewState: null, execLine: 0, execKind: 'current' };
      docs.set(id, d);
      setBreakpointLines(d, breakpoints || [], false);
      d.lastBpKey = breakpointLines(d).join(',');
      model.onDidChangeContent(function () {
        reportDirty(d);
        setBreakpointLines(d, breakpointLines(d));   // breakpoints follow their lines
        if (d.id === activeId) scheduleLint();
      });
      model.onDidChangeOptions(function () { if (d.id === activeId) reportIndent(); });
      reportDirty(d);
    }

    function activate(id) {
      const d = docs.get(id);
      if (!d) return;
      const cur = active();
      if (cur && cur !== d) cur.viewState = editor.saveViewState();
      activeId = id;
      if (editor.getModel() !== d.model) editor.setModel(d.model);
      if (d.viewState) editor.restoreViewState(d.viewState);
      applyReadOnly();
      reportIndent();
      const p = editor.getPosition();
      if (p) post({ type: 'cursor', line: p.lineNumber, col: p.column });
      scheduleLint(0);
      editor.focus();
    }

    function closeDoc(id) {
      const d = docs.get(id);
      if (!d) return;
      if (activeId === id) { activeId = null; editor.setModel(null); }
      d.model.dispose();
      docs.delete(id);
    }

    editor.onDidChangeCursorPosition(function (e) {
      post({ type: 'cursor', line: e.position.lineNumber, col: e.position.column });
    });

    // ---- Breakpoints (glyph margin / line numbers) -------------------------
    function bpOptions() {
      return {
        isWholeLine: true,
        glyphMarginClassName: 'pye-bp',
        glyphMarginHoverMessage: { value: 'Breakpoint (click to remove)' },
        stickiness: monaco.editor.TrackedRangeStickiness.NeverGrowsWhenTypingAtEdges
      };
    }

    function breakpointLines(d) {
      const set = new Set();
      d.bpIds.forEach(function (i) {
        const r = d.model.getDecorationRange(i);
        if (r) set.add(r.startLineNumber);
      });
      return Array.from(set).sort(function (a, b) { return a - b; });
    }

    function setBreakpointLines(d, lines, notify) {
      const max = d.model.getLineCount();
      const unique = Array.from(new Set(lines)).filter(function (l) { return l >= 1 && l <= max; });
      d.bpIds = d.model.deltaDecorations(d.bpIds, unique.map(function (l) {
        return { range: new monaco.Range(l, 1, l, 1), options: bpOptions() };
      }));
      if (notify !== false) reportBreakpoints(d);
    }

    function reportBreakpoints(d) {
      const lines = breakpointLines(d);
      const key = lines.join(',');
      if (key !== d.lastBpKey) {
        d.lastBpKey = key;
        post({ type: 'breakpoints', id: d.id, lines: lines });
        if (d.execLine) setExecutionLine(d, d.execLine, d.execKind);
      }
    }

    function toggleBreakpoint(d, line) {
      const lines = breakpointLines(d);
      const i = lines.indexOf(line);
      if (i >= 0) lines.splice(i, 1); else lines.push(line);
      setBreakpointLines(d, lines);
    }

    const hoverCollection = editor.createDecorationsCollection();
    const T = monaco.editor.MouseTargetType;
    editor.onMouseDown(function (e) {
      const d = active();
      if (!d || !e.target.position) return;
      if (e.target.type === T.GUTTER_GLYPH_MARGIN || e.target.type === T.GUTTER_LINE_NUMBERS) {
        toggleBreakpoint(d, e.target.position.lineNumber);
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

    // ---- Execution line (paused here / selected frame / exception) ---------
    // Only one document shows it at a time.
    function setExecutionLine(d, line, kind) {
      docs.forEach(function (o) {
        if (o !== d && o.execIds.length) { o.execIds = o.model.deltaDecorations(o.execIds, []); o.execLine = 0; }
      });
      if (!d) return;
      d.execLine = line || 0; d.execKind = kind || 'current';
      if (!line) { d.execIds = d.model.deltaDecorations(d.execIds, []); return; }
      const cls = { current: 'pye-exec-line', frame: 'pye-frame-line', exception: 'pye-exc-line' }[kind] || 'pye-exec-line';
      let glyph = kind === 'exception' ? 'pye-exc-arrow' : (kind === 'frame' ? 'pye-frame-arrow' : 'pye-exec-arrow');
      // A breakpoint on the same line stays visible under the arrow.
      if (breakpointLines(d).indexOf(line) >= 0) glyph += ' pye-has-bp';
      d.execIds = d.model.deltaDecorations(d.execIds, [{
        range: new monaco.Range(line, 1, line, 1),
        options: { isWholeLine: true, className: cls, glyphMarginClassName: glyph,
                   overviewRuler: { color: kind === 'exception' ? '#E5484D' : '#F5C400', position: monaco.editor.OverviewRulerLane.Full } }
      }]);
      if (d.id === activeId) editor.revealLineInCenterIfOutsideViewport(line);
    }

    // ---- Code intelligence (Resources/Backend/egepy_lsp.py via Swift) -------
    let lspSeq = 0;
    const lspPending = new Map();
    function lsp(method, params) {
      return new Promise(function (resolve) {
        const id = ++lspSeq;
        lspPending.set(id, resolve);
        params = params || {};
        if (params.docId === undefined) params.docId = activeId;
        post({ type: 'lsp', id: id, method: method, params: params });
        setTimeout(function () {
          if (lspPending.has(id)) { lspPending.delete(id); resolve(null); }
        }, 9000);
      });
    }
    function isMain(model) { return !!model && model === editor.getModel(); }
    function at(model, position) {
      return { source: model.getValue(), line: position.lineNumber, column: position.column - 1 };
    }
    const K = monaco.languages.CompletionItemKind;
    const kinds = { module: K.Module, class: K.Class, instance: K.Variable, function: K.Function,
                    param: K.Field, path: K.File, keyword: K.Keyword, property: K.Property,
                    statement: K.Variable };

    monaco.languages.registerCompletionItemProvider('python', {
      triggerCharacters: ['.'],
      provideCompletionItems: async function (model, position, context, token) {
        if (!isMain(model)) return { suggestions: [] };
        const res = await lsp('complete', at(model, position));
        if (!res || token.isCancellationRequested) return { suggestions: [] };
        const word = model.getWordUntilPosition(position);
        const range = new monaco.Range(position.lineNumber, word.startColumn, position.lineNumber, word.endColumn);
        return {
          suggestions: res.items.map(function (c, i) {
            return { label: c.label, kind: kinds[c.kind] !== undefined ? kinds[c.kind] : K.Variable,
                     insertText: c.insert || c.label, range: range,
                     sortText: String(i).padStart(4, '0'), egepy: { gen: res.gen, index: i } };
          })
        };
      },
      resolveCompletionItem: async function (item) {
        if (!item.egepy) return item;
        const r = await lsp('resolve', item.egepy);
        if (r) {
          item.detail = r.detail;
          if (r.doc) item.documentation = { value: '```text\n' + r.doc + '\n```' };
        }
        return item;
      }
    });

    monaco.languages.registerHoverProvider('python', {
      provideHover: async function (model, position) {
        if (!isMain(model) || !model.getWordAtPosition(position)) return null;
        const r = await lsp('hover', at(model, position));
        return r ? { contents: [{ value: r.markdown }] } : null;
      }
    });

    monaco.languages.registerSignatureHelpProvider('python', {
      signatureHelpTriggerCharacters: ['(', ','],
      signatureHelpRetriggerCharacters: [','],
      provideSignatureHelp: async function (model, position) {
        if (!isMain(model)) return null;
        const sigs = await lsp('signature', at(model, position));
        if (!sigs || !sigs.length) return null;
        return {
          value: {
            signatures: sigs.map(function (s) {
              return { label: s.label, documentation: s.doc ? { value: '```text\n' + s.doc + '\n```' } : undefined,
                       parameters: s.params.map(function (p) { return { label: p }; }) };
            }),
            activeSignature: 0,
            activeParameter: sigs[0].active == null ? 0 : sigs[0].active
          },
          dispose: function () {}
        };
      }
    });

    // Go to definition (F12, Cmd-click). Another file opens in a tab (Swift),
    // read-only when it belongs to Python or an installed package.
    monaco.languages.registerDefinitionProvider('python', {
      provideDefinition: async function (model, position) {
        if (!isMain(model)) return null;
        const defs = await lsp('definition', at(model, position));
        if (!defs) return null;
        return defs.map(function (d) {
          let uri = model.uri;
          if (d.source != null) {
            uri = monaco.Uri.file(d.path);
            // A hidden model lets Monaco preview the definition on Cmd-hover.
            if (!monaco.editor.getModel(uri)) monaco.editor.createModel(d.source, 'python', uri);
          }
          return { uri: uri, range: new monaco.Range(d.line, d.column + 1, d.line, d.column + 1 + d.name.length) };
        });
      }
    });
    if (monaco.editor.registerEditorOpener) {
      monaco.editor.registerEditorOpener({
        openCodeEditor: function (source, resource, selectionOrPosition) {
          const d = active();
          if (d && resource.toString() === d.model.uri.toString()) return false;   // same file: default jump
          let line = 1, column = 1;
          if (selectionOrPosition) {
            line = selectionOrPosition.startLineNumber || selectionOrPosition.lineNumber || 1;
            column = selectionOrPosition.startColumn || selectionOrPosition.column || 1;
          }
          post({ type: 'openLocation', path: resource.fsPath, line: line, column: column });
          return true;
        }
      });
    }

    // Live diagnostics (pyflakes) for the active document, debounced so
    // typing is never blocked.
    let lintTimer = null;
    const S = monaco.MarkerSeverity;
    async function lint() {
      const d = active();
      if (!d || d.readOnly) return;
      const model = d.model, version = model.getVersionId();
      const items = await lsp('lint', { source: model.getValue(), docId: d.id });
      if (!items || model.isDisposed() || model.getVersionId() !== version) return;   // stale
      monaco.editor.setModelMarkers(model, 'pyflakes', items.map(function (x) {
        return { startLineNumber: x.line, startColumn: x.column + 1, endLineNumber: x.line,
                 endColumn: x.endColumn + 1, message: x.message, source: x.code,
                 severity: x.severity === 'error' ? S.Error : (x.severity === 'info' ? S.Info : S.Warning),
                 tags: x.unnecessary ? [monaco.MarkerTag.Unnecessary] : [] };
      }));
    }
    function scheduleLint(delay) {
      clearTimeout(lintTimer);
      lintTimer = setTimeout(lint, delay === undefined ? 350 : delay);
    }

    window.editorAPI = {
      openDoc: function (id, text, path, breakpoints, readOnly, dirty) {
        openDoc(id, text, path, breakpoints, readOnly, dirty);
      },
      activate: function (id) { activate(id); },
      closeDoc: function (id) { closeDoc(id); },
      setText: function (id, text) {                     // replace content, keep it as "saved"
        const d = docs.get(id);
        if (!d) return;
        d.model.setValue(text);
        d.model.pushStackElement();
        d.savedVersion = d.model.getAlternativeVersionId();
        reportDirty(d);
      },
      setPath: function (id, path) {                     // after Save As: same text, new identity
        const d = docs.get(id);
        if (!d) return;
        const text = d.model.getValue(), bps = breakpointLines(d), wasActive = activeId === id;
        const view = wasActive ? editor.saveViewState() : d.viewState;
        const version = d.model.getAlternativeVersionId(), dirty = version !== d.savedVersion;
        closeDoc(id);
        openDoc(id, text, path, bps, false, dirty);
        docs.get(id).viewState = view;
        if (wasActive) activate(id);
      },
      snapshot: function (id) {
        const d = docs.get(id || activeId);
        return d ? { text: d.model.getValue(), version: d.model.getAlternativeVersionId() } : null;
      },
      markSaved: function (id, version) {
        const d = docs.get(id);
        if (!d) return;
        d.savedVersion = version;
        reportDirty(d);
      },
      setTheme: function (dark) {
        monaco.editor.setTheme(dark ? 'egepy-dark' : 'egepy-light');
        document.body.classList.toggle('dark', !!dark);
      },
      setBreakpoints: function (id, lines) {
        const d = docs.get(id);
        if (!d) return;
        setBreakpointLines(d, lines || [], false);
        d.lastBpKey = breakpointLines(d).join(',');
      },
      getBreakpoints: function (id) { const d = docs.get(id || activeId); return d ? breakpointLines(d) : []; },
      toggleBreakpointAtCursor: function () {
        const d = active();
        if (d) toggleBreakpoint(d, editor.getPosition().lineNumber);
      },
      clearBreakpoints: function () { const d = active(); if (d) setBreakpointLines(d, []); },
      setExecutionLine: function (id, line, kind) { setExecutionLine(id ? docs.get(id) : null, line, kind); },
      flashLine: function (line) {
        const c = editor.createDecorationsCollection([{ range: new monaco.Range(line, 1, line, 1),
          options: { isWholeLine: true, className: 'pye-flash-line' } }]);
        setTimeout(function () { c.clear(); }, 1400);
      },
      setReadOnly: function (ro) { debugReadOnly = !!ro; applyReadOnly(); },
      setFontSize: function (size) { editor.updateOptions({ fontSize: size }); },
      focus: function () { editor.focus(); },
      trigger: function (action) { editor.focus(); editor.trigger('menu', action, null); },
      revealLine: function (line, column) {
        editor.revealLineInCenter(line);
        editor.setPosition({ lineNumber: line, column: column || 1 });
        editor.focus();
      },
      activeId: function () { return activeId; }
    };

    // Test hooks (SelfTest): the same bridge the providers use.
    window.editorAPI.lspCall = function (method, params) { return lsp(method, params); };
    window.editorAPI.lspResponse = function (id, result) {
      const resolve = lspPending.get(id);
      if (resolve) { lspPending.delete(id); resolve(result); }
    };
    window.editorAPI.markers = function () {
      const d = active();
      if (!d) return [];
      return monaco.editor.getModelMarkers({ owner: 'pyflakes', resource: d.model.uri }).map(function (m) {
        return { line: m.startLineNumber, code: m.source, severity: m.severity };
      });
    };

    post({ type: 'ready' });
  });
})();
