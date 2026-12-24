//! The knowledge graph: documents as dots, links as lines (Swift: WorkspaceGraphView.swift).
//!
//! How everything lies and moves is decided in the crate `graph`. In here are its paint, the mouse and the controls.

mod controls;
mod drawing;
mod list;
mod mouse;
mod scene;
mod view;

pub use view::GraphView;
