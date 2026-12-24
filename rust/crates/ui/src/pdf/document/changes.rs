//! Changes to annotations that are on their way to the file.
//!
//! The window does not wait for the server: it shows what it has asked for, and leaves out what the
//! picture of the page still shows but is no longer true.

use model::pdf::{Annotation, AnnotationShape, PdfEdit};

/// The latest change to one annotation.
#[derive(Clone, PartialEq)]
pub struct Change {
    pub id: String,
    /// `None` once it is gone.
    pub now: Option<Annotation>,
    /// The number of the job that saves it.
    pub job: u64,
    /// The file has it, but maybe not the picture of the page.
    pub is_saved: bool,
}

/// What an edit does to annotations, one by one.
pub fn changes_of(edit: &PdfEdit, job: u64) -> Vec<Change> {
    let change = |id: &String, now| Change { id: id.clone(), now, job, is_saved: false };
    let all = edit.parts().iter().flat_map(|part| match part {
        PdfEdit::AddAnnotation { id, page, color, shape } | PdfEdit::UpdateAnnotation { id, page, color, shape } => {
            let (bounds, shape) = (shape.bounds(), without_picture(shape));
            vec![change(id, Some(Annotation { id: id.clone(), page: *page, bounds, color: *color, shape }))]
        }
        PdfEdit::RemoveAnnotations { ids } => ids.iter().map(|id| change(id, None)).collect(),
        _ => Vec::new(),
    });
    all.collect()
}

/// Lists are copied all the time, and pictures are large.
fn without_picture(shape: &AnnotationShape) -> AnnotationShape {
    match shape {
        AnnotationShape::Picture { place, .. } => AnnotationShape::Picture { place: *place, png: None },
        _ => shape.clone(),
    }
}

/// Takes in new changes. Each one stands for everything before it.
pub fn merge(changes: &mut Vec<Change>, new: Vec<Change>) {
    changes.retain(|old| new.iter().all(|new| new.id != old.id));
    changes.extend(new);
}

/// The annotations of a file, with the changes it does not have yet.
pub fn apply(known: &[Annotation], changes: &[Change]) -> Vec<Annotation> {
    let mut all = known.to_vec();
    for change in changes.iter().filter(|change| !change.is_saved) {
        let at = all.iter().position(|annotation| annotation.id == change.id);
        match (at, &change.now) {
            (Some(at), Some(now)) => all[at] = now.clone(),
            (Some(at), None) => drop(all.remove(at)),
            (None, Some(now)) => all.push(now.clone()),
            (None, None) => {}
        }
    }
    all
}

/// Whether `later` can take the place of `earlier`, because both only change the same annotation.
pub fn is_repeated(earlier: &PdfEdit, later: &PdfEdit) -> bool {
    match (earlier, later) {
        (PdfEdit::UpdateAnnotation { id, .. }, PdfEdit::UpdateAnnotation { id: other, .. }) => id == other,
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use model::pdf::{InkColor, NOTE_SIZE, Point};

    fn note(x: f64) -> AnnotationShape {
        AnnotationShape::Note { at: Point { x, y: 0.0 }, text: String::new() }
    }

    fn moved(id: &str, x: f64) -> PdfEdit {
        PdfEdit::UpdateAnnotation { id: id.into(), page: 0, color: InkColor::Blue, shape: note(x) }
    }

    #[test]
    fn the_latest_change_counts_until_the_file_has_it() {
        let known =
            Annotation { id: "a".into(), page: 0, bounds: note(1.0).bounds(), color: InkColor::Blue, shape: note(1.0) };
        let mut changes = Vec::new();
        merge(&mut changes, changes_of(&moved("a", 5.0), 1));
        merge(&mut changes, changes_of(&moved("a", 9.0), 2));
        assert_eq!(changes.len(), 1);
        let shown = apply(std::slice::from_ref(&known), &changes);
        assert_eq!((shown[0].bounds.x, shown[0].bounds.width), (9.0, NOTE_SIZE));

        changes[0].is_saved = true;
        assert_eq!(apply(std::slice::from_ref(&known), &changes)[0].bounds.x, 1.0);

        merge(&mut changes, changes_of(&PdfEdit::RemoveAnnotations { ids: vec!["a".into()] }, 3));
        assert!(apply(&[known], &changes).is_empty());
    }

    #[test]
    fn only_changes_of_the_same_annotation_replace_each_other() {
        assert!(is_repeated(&moved("a", 1.0), &moved("a", 2.0)));
        assert!(!is_repeated(&moved("a", 1.0), &moved("b", 2.0)));
    }
}
