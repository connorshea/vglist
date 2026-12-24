import { computed } from "vue";
import type { DocumentNode } from "graphql";
import { useQuery } from "@/composables/useGraphQL";
import { useUrlPage } from "@/composables/useUrlPage";
import { offsetCursor } from "@/utils/pagination";

interface PagedConnection<TNode> {
  nodes: TNode[];
  pageInfo: { hasNextPage: boolean };
}

interface UseUrlPagedConnectionOptions<TData, TNode> {
  // Picks the connection out of the query's result.
  select: (data: TData) => PagedConnection<TNode> | null | undefined;
  pageSize?: number;
}

/**
 * Loads one page of a GraphQL connection that takes `first` and `after`. The
 * page number lives in the URL (`?page=N`), so a reload or a shared link opens
 * the same page and Back and Forward step between pages. The API's cursors are
 * offsets, so any page is a single request.
 */
export function useUrlPagedConnection<TData, TNode>(
  query: DocumentNode,
  options: UseUrlPagedConnectionOptions<TData, TNode>
) {
  const pageSize = options.pageSize ?? 50;
  const { page, goToPage } = useUrlPage();

  const { data, loading, error, refetch } = useQuery<TData>(query, {
    variables: () => ({
      first: pageSize,
      after: offsetCursor((page.value - 1) * pageSize)
    })
  });

  const connection = computed(() => (data.value ? options.select(data.value) : null));
  const nodes = computed(() => connection.value?.nodes ?? []);
  const hasNextPage = computed(() => connection.value?.pageInfo.hasNextPage ?? false);
  // True once a page has arrived. Later page loads keep the old rows up.
  const loaded = computed(() => data.value !== null);
  const errorMessage = computed(() => error.value?.message ?? null);

  return { nodes, loaded, loading, error: errorMessage, page, hasNextPage, goToPage, refetch };
}
