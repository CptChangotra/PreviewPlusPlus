//! The knowledge graph without its paint: what it shows, where everything lies and how it moves
//! (Swift: GraphLayoutEngine.swift and Views/Graph).
//!
//! * `snapshot` picks the documents and links that the filters let through, and finds a first place for each.
//! * `physics` pushes and pulls them until the picture is at rest.
//! * `motion` is all that only the eyes see: the camera, the opening, and dots that make room for the pointer.
//! * `frame` puts both together into the dots and lines of one moment.
//! * `stage` is the whole of it, for whoever draws it and passes on what the mouse does.

mod frame;
mod grid;
mod labels;
mod motion;
mod options;
mod physics;
mod point;
mod sizes;
mod snapshot;
mod stage;

pub use frame::Frame;
pub use labels::{Rect, place_label};
pub use motion::Leaving;
pub use options::Filters;
pub use point::Point;
pub use snapshot::{Node, Snapshot};
pub use stage::Stage;

/// The angle between two seeds of a sunflower. Points along it never line up.
const GOLDEN_ANGLE: f64 = 2.399_963_229_728_653;
