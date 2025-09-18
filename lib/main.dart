import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as p;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MyApp());
}

class DatabaseEntry {
  final String name;
  final String path;
  DatabaseEntry({required this.name, required this.path});

  Map<String, dynamic> toJson() => {'name': name, 'path': path};

  static DatabaseEntry fromJson(Map<String, dynamic> j) =>
      DatabaseEntry(name: j['name'], path: j['path']);
}

class DatabaseRegistry {
  static const _kKey = 'registered_dbs';

  Future<List<DatabaseEntry>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kKey);
    if (raw == null) return [];
    final list = jsonDecode(raw) as List;
    return list.map((e) => DatabaseEntry.fromJson(e)).toList();
  }

  Future<void> save(List<DatabaseEntry> entries) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(entries.map((e) => e.toJson()).toList());
    await prefs.setString(_kKey, raw);
  }

  Future<void> add(DatabaseEntry e) async {
    final list = await load();
    list.add(e);
    await save(list);
  }

  Future<void> remove(DatabaseEntry e) async {
    final list = await load();
    list.removeWhere((it) => it.path == e.path);
    await save(list);
  }
}

class MyApp extends StatelessWidget {
  final DatabaseRegistry registry = DatabaseRegistry();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SQLite Manager',
      theme: ThemeData(primarySwatch: Colors.indigo),
      home: HomePage(registry: registry),
    );
  }
}

class HomePage extends StatefulWidget {
  final DatabaseRegistry registry;
  HomePage({required this.registry});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<DatabaseEntry> _entries = [];
  DatabaseEntry? _selected;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entries = await widget.registry.load();
    setState(() {
      _entries = entries;
    });
  }

  void _openCreate() async {
    final result = await Navigator.push<DatabaseEntry>(
        context, MaterialPageRoute(builder: (_) => CreateDbPage()));
    if (result != null) {
      await widget.registry.add(result);
      await _load();
      // open editor directly
      _openEditor(result);
    }
  }

  void _openEditor(DatabaseEntry entry) {
    Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) => SqlEditorPage(entry: entry, onDelete: () async {
              await widget.registry.remove(entry);
              await _load();
            })));
  }

  void _removeEntry(DatabaseEntry e) async {
    final confirm = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('Remover base'),
          content: Text('Remover registro "${e.name}" da lista? O arquivo não será apagado.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text('Remover')),
          ],
        ));
    if (confirm == true) {
      await widget.registry.remove(e);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('SQLite Manager'),
      ),
      drawer: Drawer(
        child: Column(
          children: [
            DrawerHeader(child: Row(
              children: [
                Icon(Icons.storage, size: 36),
                SizedBox(width: 12),
                Expanded(child: Text('Bases registradas', style: TextStyle(fontSize: 20))),
              ],
            )),
            Expanded(
              child: _entries.isEmpty
                  ? Center(child: Text('Nenhuma base registrada'))
                  : ListView.builder(
                itemCount: _entries.length,
                itemBuilder: (_, i) {
                  final e = _entries[i];
                  return ListTile(
                    title: Text(e.name),
                    subtitle: Text(e.path, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () {
                      Navigator.pop(context); // fechar drawer
                      _openEditor(e);
                    },
                    trailing: IconButton(
                      icon: Icon(Icons.delete_outline),
                      tooltip: 'Remover da lista',
                      onPressed: () => _removeEntry(e),
                    ),
                    onLongPress: () => _removeEntry(e),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12.0),
              child: ElevatedButton.icon(
                  icon: Icon(Icons.add),
                  label: Text('Criar nova base'),
                  onPressed: () {
                    Navigator.pop(context);
                    _openCreate();
                  }),
            )
          ],
        ),
      ),
      body: Center(
        child: Text(
          'Abra o menu lateral (≡) e selecione ou crie uma base.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18),
        ),
      ),
    );
  }
}

class CreateDbPage extends StatefulWidget {
  @override
  State<CreateDbPage> createState() => _CreateDbPageState();
}

class _CreateDbPageState extends State<CreateDbPage> {
  final _nameCtrl = TextEditingController();
  bool _useDefaultDir = true;
  String? _chosenDir;
  bool _creating = false;

  Future<String> _defaultDirPath() async {
    final dir = await getApplicationDocumentsDirectory();
    return dir.path;
  }

  Future<void> _pickDirectory() async {
    final dir = await FilePicker.platform.getDirectoryPath();
    if (dir != null) {
      setState(() {
        _chosenDir = dir;
      });
    }
  }

  Future<void> _create() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Digite o nome da base')));
      return;
    }
    setState(() => _creating = true);
    try {
      final fileName = name.endsWith('.db') ? name : '$name.db';
      String dirPath;
      if (_useDefaultDir) {
        dirPath = await _defaultDirPath();
      } else {
        if (_chosenDir == null) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Escolha uma pasta')));
          setState(() => _creating = false);
          return;
        }
        dirPath = _chosenDir!;
      }
      final fullPath = p.join(dirPath, fileName);

      // create parent dir if needed
      final parent = Directory(p.dirname(fullPath));
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }

      // open (and create) database
      final db = await openDatabase(fullPath);
      await db.close();

      final entry = DatabaseEntry(name: name, path: fullPath);
      Navigator.pop(context, entry);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erro ao criar: $e')));
    } finally {
      setState(() => _creating = false);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Widget _dirChooser() {
    if (_useDefaultDir) {
      return FutureBuilder<String>(
        future: _defaultDirPath(),
        builder: (context, snap) {
          if (snap.hasData) {
            return Text('Pasta padrão: ${snap.data}');
          }
          return Text('Obtendo pasta padrão...');
        },
      );
    } else {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_chosenDir ?? 'Nenhuma pasta escolhida'),
          SizedBox(height: 8),
          ElevatedButton.icon(
            icon: Icon(Icons.folder_open),
            label: Text('Escolher pasta'),
            onPressed: _pickDirectory,
          )
        ],
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Criar nova base'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: InputDecoration(labelText: 'Nome da base (sem .db ou com .db)'),
            ),
            SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ListTile(
                    title: Text('Salvar em pasta padrão'),
                    leading: Radio<bool>(value: true, groupValue: _useDefaultDir, onChanged: (v) => setState(() => _useDefaultDir = v!)),
                  ),
                ),
                Expanded(
                  child: ListTile(
                    title: Text('Escolher pasta'),
                    leading: Radio<bool>(value: false, groupValue: _useDefaultDir, onChanged: (v) => setState(() => _useDefaultDir = v!)),
                  ),
                )
              ],
            ),
            SizedBox(height: 8),
            _dirChooser(),
            SizedBox(height: 20),
            _creating
                ? CircularProgressIndicator()
                : ElevatedButton.icon(
              icon: Icon(Icons.create_new_folder),
              label: Text('Criar e abrir'),
              onPressed: _create,
            )
          ],
        ),
      ),
    );
  }
}

class SqlEditorPage extends StatefulWidget {
  final DatabaseEntry entry;
  final Future<void> Function()? onDelete;

  SqlEditorPage({required this.entry, this.onDelete});

  @override
  State<SqlEditorPage> createState() => _SqlEditorPageState();
}

class _SqlEditorPageState extends State<SqlEditorPage> {
  Database? _db;
  final _sqlCtrl = TextEditingController();
  String _log = '';
  List<String> _columns = [];
  List<List<dynamic>> _rows = [];
  bool _busy = false;
  List<String> _tables = [];

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final db = await openDatabase(widget.entry.path);
      setState(() {
        _db = db;
      });
      await _refreshTables();
    } catch (e) {
      setState(() {
        _log = 'Erro ao abrir DB: $e';
      });
    }
  }

  Future<void> _refreshTables() async {
    if (_db == null) return;
    try {
      final tables = await _db!.rawQuery(
          "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name");
      setState(() {
        _tables = tables.map((r) => r['name']?.toString() ?? '').toList();
      });
    } catch (e) {
      // ignore
    }
  }

  Future<void> _run() async {
    final sql = _sqlCtrl.text.trim();
    if (sql.isEmpty) return;
    if (_db == null) {
      setState(() => _log = 'DB não está aberto.');
      return;
    }
    setState(() {
      _busy = true;
      _log = '';
      _columns = [];
      _rows = [];
    });

    final firstWord = sql.split(RegExp(r'\s+')).first.toUpperCase();
    try {
      if (firstWord == 'SELECT' || firstWord == 'PRAGMA' || firstWord == 'WITH') {
        final result = await _db!.rawQuery(sql);
        if (result.isEmpty) {
          setState(() {
            _log = 'Query executada: 0 linhas retornadas.';
            _columns = [];
            _rows = [];
          });
        } else {
          final colsSet = <String>{};
          for (var r in result) colsSet.addAll(r.keys);
          final cols = colsSet.toList();
          final rows = result.map((r) => cols.map((c) => r[c]).toList()).toList();
          setState(() {
            _columns = cols;
            _rows = rows;
            _log = 'Query executada: ${rows.length} linha(s).';
          });
        }
      } else if (firstWord == 'INSERT') {
        final id = await _db!.rawInsert(sql);
        setState(() {
          _log = 'INSERT executado. last inserted id: $id';
        });
        await _refreshTables();
      } else if (firstWord == 'UPDATE') {
        final count = await _db!.rawUpdate(sql);
        setState(() {
          _log = 'UPDATE executado. $count linha(s) afetada(s).';
        });
      } else if (firstWord == 'DELETE') {
        final count = await _db!.rawDelete(sql);
        setState(() {
          _log = 'DELETE executado. $count linha(s) removida(s).';
        });
      } else {
        // fallback
        await _db!.execute(sql);
        setState(() {
          _log = 'Comando executado com sucesso.';
        });
        await _refreshTables();
      }
    } catch (e) {
      setState(() {
        _log = 'Erro: $e';
        _columns = [];
        _rows = [];
      });
    } finally {
      setState(() => _busy = false);
    }
  }

  Widget _resultsView() {
    if (_columns.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(8.0),
        child: Text(_log.isEmpty ? 'Sem resultados' : _log),
      );
    }
    // build DataTable
    final header = _columns.map((c) => DataColumn(label: Text(c, style: TextStyle(fontWeight: FontWeight.bold)))).toList();
    final data = _rows.map((r) {
      return DataRow(cells: r.map((cell) {
        final text = cell == null ? 'NULL' : cell.toString();
        return DataCell(Text(text, style: TextStyle(fontFamily: 'monospace', fontSize: 12)));
      }).toList());
    }).toList();

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(columns: header, rows: data),
    );
  }

  @override
  void dispose() {
    _sqlCtrl.dispose();
    _db?.close();
    super.dispose();
  }

  Future<void> _dropDatabaseFile() async {
    final confirm = await showDialog<bool>(
        context: context,
        builder: (_) => AlertDialog(
          title: Text('Apagar arquivo de DB'),
          content: Text('Deseja apagar o arquivo físico da base?\nCUIDADO: operação irreversível.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text('Apagar')),
          ],
        ));
    if (confirm == true) {
      try {
        await _db?.close();
        final f = File(widget.entry.path);
        if (await f.exists()) await f.delete();
        if (widget.onDelete != null) await widget.onDelete!();
        Navigator.pop(context);
      } catch (e) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erro ao apagar: $e')));
      }
    }
  }

  Future<void> _exportToFile() async {
    // simple export: copy DB file to user-chosen location (directory pick)
    final destDir = await FilePicker.platform.getDirectoryPath();
    if (destDir == null) return;
    final src = File(widget.entry.path);
    final dest = File(p.join(destDir, p.basename(widget.entry.path)));
    await src.copy(dest.path);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Cópia salva em ${dest.path}')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Editor: ${widget.entry.name}'),
        actions: [
          IconButton(onPressed: _refreshTables, icon: Icon(Icons.refresh)),
          PopupMenuButton<String>(
            onSelected: (v) async {
              if (v == 'apagar') await _dropDatabaseFile();
              if (v == 'exportar') await _exportToFile();
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'exportar', child: Text('Exportar (copiar arquivo)')),
              PopupMenuDivider(),
              PopupMenuItem(value: 'apagar', child: Text('Apagar arquivo (irrev.)', style: TextStyle(color: Colors.red))),
            ],
          )
        ],
      ),
      body: _db == null
          ? Center(child: Text('Abrindo base...'))
          : Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sqlCtrl,
                    maxLines: 6,
                    decoration: InputDecoration(
                        border: OutlineInputBorder(), hintText: 'Digite SQL aqui (ex: SELECT * FROM minha_tabela)'),
                    style: TextStyle(fontFamily: 'monospace'),
                  ),
                ),
              ],
            ),
            SizedBox(height: 8),
            Row(
              children: [
                ElevatedButton.icon(
                  onPressed: _busy ? null : _run,
                  icon: Icon(Icons.play_arrow),
                  label: Text('Executar'),
                ),
                SizedBox(width: 8),
                ElevatedButton.icon(
                  onPressed: () {
                    _sqlCtrl.clear();
                    setState(() {
                      _columns = [];
                      _rows = [];
                      _log = '';
                    });
                  },
                  icon: Icon(Icons.clear),
                  label: Text('Limpar'),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.grey),
                ),
                SizedBox(width: 16),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _tables.map((t) => Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6.0),
                        child: ActionChip(
                          label: Text(t),
                          onPressed: () {
                            _sqlCtrl.text = 'SELECT * FROM $t LIMIT 200;';
                          },
                        ),
                      )).toList(),
                    ),
                  ),
                )
              ],
            ),
            SizedBox(height: 12),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.all(8),
                decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300)),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Resultados / Log:', style: TextStyle(fontWeight: FontWeight.bold)),
                      SizedBox(height: 8),
                      _resultsView(),
                      SizedBox(height: 8),
                      Text(_log, style: TextStyle(color: Colors.blueGrey)),
                    ],
                  ),
                ),
              ),
            )
          ],
        ),
      ),
    );
  }
}
