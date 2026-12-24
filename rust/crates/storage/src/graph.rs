//! Where the dots of a workspace's graph lay the last time (Swift: savePositions in GraphLayoutEngine.swift).

use crate::{Result, Store};
use model::link::GraphPlaces;
use rusqlite::{OptionalExtension, params};
use uuid::Uuid;

impl Store {
    pub fn graph_places(&self, workspace: Uuid) -> Result<GraphPlaces> {
        let places = self
            .connection()
            .query_row("SELECT places FROM graph_places WHERE workspace_id = ?1", [workspace.to_string()], |row| {
                row.get::<_, String>(0)
            })
            .optional()?;
        Ok(places.and_then(|places| serde_json::from_str(&places).ok()).unwrap_or_default())
    }

    pub fn save_graph_places(&self, workspace: Uuid, places: &GraphPlaces) -> Result<()> {
        self.connection().execute(
            "INSERT INTO graph_places (workspace_id, places) VALUES (?1, ?2)
             ON CONFLICT (workspace_id) DO UPDATE SET places = excluded.places",
            params![workspace.to_string(), serde_json::to_string(places)?],
        )?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::workspace::{Workspace, WorkspaceColor};

    #[test]
    fn places_are_kept_until_the_workspace_goes() {
        let store = Store::in_memory().unwrap();
        let workspace = Workspace::folder("Algebra", "/study/Algebra", WorkspaceColor::Rose);
        store.save_workspace(&workspace).unwrap();
        assert!(store.graph_places(workspace.id).unwrap().is_empty());
        let places = GraphPlaces::from([("a.md".to_owned(), (1.5, -20.0))]);
        store.save_graph_places(workspace.id, &places).unwrap();
        store.save_graph_places(workspace.id, &places).unwrap();
        assert_eq!(store.graph_places(workspace.id).unwrap(), places);
        store.delete_workspace(workspace.id).unwrap();
        assert!(store.graph_places(workspace.id).unwrap().is_empty());
    }
}
