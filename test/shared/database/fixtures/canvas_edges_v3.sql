CREATE TABLE canvas_edges (
  id TEXT NOT NULL PRIMARY KEY,
  canvas_id TEXT NOT NULL,
  source_node_id TEXT NOT NULL,
  target_node_id TEXT NOT NULL,
  type TEXT NOT NULL DEFAULT 'association',
  label TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  UNIQUE (canvas_id, source_node_id, target_node_id, type)
);
CREATE INDEX canvas_edges_by_canvas_id ON canvas_edges (canvas_id);
CREATE INDEX canvas_edges_by_source ON canvas_edges (source_node_id);
CREATE UNIQUE INDEX canvas_edges_unique
  ON canvas_edges (canvas_id, source_node_id, target_node_id, type);
