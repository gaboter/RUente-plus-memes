/// Characters of eslav_PP-OCRv5_mobile_rec, from its inference.yml: Russian,
/// Ukrainian, Belarusian, Bulgarian and English.
const CHARACTERS: &str = include_str!("eslav_dict.txt");

const BLANK_TOKEN: &str = "blank";
const SPACE_TOKEN: &str = " ";

pub(crate) fn entries() -> Vec<String> {
    std::iter::once(BLANK_TOKEN)
        .chain(CHARACTERS.lines())
        .chain(std::iter::once(SPACE_TOKEN))
        .map(str::to_string)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn has_every_russian_and_english_letter_once() {
        let entries = entries();
        assert_eq!(entries.first().map(String::as_str), Some("blank"));
        assert_eq!(entries.last().map(String::as_str), Some(" "));
        for letter in ('а'..='я')
            .chain('А'..='Я')
            .chain(['ё', 'Ё'])
            .chain('a'..='z')
            .chain('A'..='Z')
        {
            let count = entries.iter().filter(|e| **e == letter.to_string()).count();
            assert_eq!(count, 1, "{letter}");
        }
        assert!(entries[1..].iter().all(|e| e.chars().count() == 1));
    }
}
