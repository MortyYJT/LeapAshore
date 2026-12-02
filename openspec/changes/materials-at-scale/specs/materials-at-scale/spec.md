## ADDED Requirements

### Requirement: A program read only in part says so

When the reader hands in a program's materials with a note of what could not be read, the catalogue
SHALL keep that note with the program, and every place that shows the program's materials (the
program API, the applicant's records, the advisor's application tool, the materials page) SHALL say
the list may be incomplete.

#### Scenario: A linked documents page was blocked

- **WHEN** the reader hands in two entries from the program page and `--unread "the linked documents page refused us"`
- **THEN** the program shows its two entries and a note that the list may be incomplete

### Requirement: A PDF answer is read as text

A fetched PDF SHALL be stored as the text of its pages; an unreadable PDF SHALL be stored as no text.

#### Scenario: A documents checklist in a PDF

- **WHEN** a program page links to a PDF that lists the documents
- **THEN** the snapshot of that PDF holds its lines and quotes can be checked against them
