import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { api, type BookDetail, type BookPatch } from '../api/client';
import { removeLater, useHidden } from '../shell/Undo';

/** The shelf, what was read last first. One just removed is already off it. */
export const useBooks = () => {
  const hidden = useHidden();
  return useQuery({
    queryKey: ['books'],
    queryFn: api.books,
    select: (books) => books.filter((book) => !hidden.has(`book:${String(book.id)}`)),
  });
};

/** What a sitting may hold of the book being read. Kept under the books, so that it is asked for
 * again whenever they change. */
export const useBookSitting = () =>
  useQuery({ queryKey: ['books', 'sitting'], queryFn: api.bookSitting });

export const useBookMail = () => useQuery({ queryKey: ['book-mail'], queryFn: api.bookMail });

export function useSetBookMail() {
  const queries = useQueryClient();
  return useMutation({
    mutationFn: api.setBookMail,
    onSuccess: (mail) => {
      queries.setQueryData(['book-mail'], mail);
    },
  });
}

/** How long and how much the owner has read, in all books and in the one being read. */
export const useReading = () => useQuery({ queryKey: ['reading'], queryFn: api.reading });

/** One book. Not asked for until there is an id. */
export const useBook = (id: number | undefined) =>
  useQuery({
    queryKey: ['book', id],
    queryFn: () => api.book(id ?? 0),
    enabled: id !== undefined,
    // Asked for afresh each time it is opened: the place may have moved on another device.
    gcTime: 0,
    // Not while it is open: what the server says of the place would be older than the page.
    staleTime: Infinity,
  });

/** What everything that changes a book does with the server's answer. */
function useKeep() {
  const queries = useQueryClient();
  return (book: BookDetail) => {
    queries.setQueryData(['book', book.id], book);
    void queries.invalidateQueries({ queryKey: ['books'] });
    void queries.invalidateQueries({ queryKey: ['reading'] });
    void queries.invalidateQueries({ queryKey: ['counts'] });
  };
}

export const useAddBook = () => useMutation({ mutationFn: api.addBook, onSuccess: useKeep() });

export const useChangeBook = () =>
  useMutation({
    mutationFn: ({ id, ...patch }: BookPatch & { id: number }) => api.changeBook(id, patch),
    onSuccess: useKeep(),
  });

/** Asks Open Library for a book's details, or takes those of the match chosen. */
export const useBookDetails = () =>
  useMutation({
    mutationFn: ({ id, key, again }: { id: number; key?: string; again?: boolean }) =>
      api.bookDetails(id, key, again),
    onSuccess: useKeep(),
  });

/** Takes a book off the shelf at once, and for real once the Undo has passed. */
export function useRemoveBook() {
  const queries = useQueryClient();
  return (book: { id: number; title: string }, says = `${book.title} removed`) => {
    removeLater(says, [`book:${String(book.id)}`], async () => {
      await api.removeBook(book.id);
      await Promise.all([
        queries.invalidateQueries({ queryKey: ['books'] }),
        queries.invalidateQueries({ queryKey: ['reading'] }),
        queries.invalidateQueries({ queryKey: ['counts'] }),
      ]);
    });
  };
}
