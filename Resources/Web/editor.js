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
      contextmenu: true
    });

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
    editor.onDidChangeCursorPosition(function (e) {
      post({ type: 'cursor', line: e.position.lineNumber, col: e.position.column });
    });

    window.editorAPI = {
      setText: function (text) {
        const model = editor.getModel();
        model.setValue(text);
        model.pushStackElement();
        savedVersion = model.getAlternativeVersionId();
        lastDirty = false;
        post({ type: 'dirty', dirty: false });
        editor.setPosition({ lineNumber: 1, column: 1 });
        editor.revealLine(1);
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
      },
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
