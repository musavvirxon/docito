import { Helmet } from "react-helmet-async";
import { useLocation } from "react-router-dom";

type SEOProps = {
  title: string;
  description: string;
  canonical?: string;
  image?: string; // absolute or relative
  noindex?: boolean;
  jsonLd?: Record<string, any>;
};

const siteName = "Docito";
const siteUrl = "https://docito.app";
const defaultImage = `${siteUrl}/logos/social/docito-og-image.png`;

export default function SEO({
  title,
  description,
  canonical,
  image,
  noindex,
  jsonLd,
}: SEOProps) {
  const location = useLocation();
  const pageUrl = `${siteUrl}${location.pathname}`;
  const fullTitle = `${title} | ${siteName}`;
  const img = image
    ? (/^https?:\/\//i.test(image) ? image : `${siteUrl}${image.startsWith("/") ? "" : "/"}${image}`)
    : defaultImage;

  return (
    <Helmet>
      <title>{fullTitle}</title>
      <meta name="description" content={description} />

      {noindex ? <meta name="robots" content="noindex,nofollow" /> : null}
      {canonical ? <link rel="canonical" href={canonical} /> : null}

      {/* OpenGraph */}
      <meta property="og:site_name" content={siteName} />
      <meta property="og:title" content={fullTitle} />
      <meta property="og:description" content={description} />
      <meta property="og:type" content="website" />
      <meta property="og:url" content={pageUrl} />
      <meta name="twitter:url" content={pageUrl} />
      <meta property="og:image" content={img} />

      {/* Twitter */}
      <meta name="twitter:card" content="summary_large_image" />
      <meta name="twitter:title" content={fullTitle} />
      <meta name="twitter:description" content={description} />
      <meta name="twitter:image" content={img} />

      {/* Structured Data */}
      {jsonLd ? (
        <script type="application/ld+json">{JSON.stringify(jsonLd)}</script>
      ) : null}
    </Helmet>
  );
}
