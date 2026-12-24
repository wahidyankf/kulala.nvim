import { Badges } from '@site/src/components/Badges';
import Heading from '@theme/Heading';
import { HomepageFeatures } from '@site/src/components/HomepageFeatures';
import type { JSX } from 'react';
import Layout from '@theme/Layout';
import Link from '@docusaurus/Link';
import { clsx } from 'clsx';
import styles from './index.module.css';
import useDocusaurusContext from '@docusaurus/useDocusaurusContext';

const HomepageHeader = (): JSX.Element => {
  const { siteConfig } = useDocusaurusContext();
  return (
    <header className={clsx('hero hero--primary', styles.heroBanner)}>
      <div className="container">
        <Heading as="h1" className="hero__title">
          {siteConfig.title}
        </Heading>
        <p className="hero__subtitle">{siteConfig.tagline}</p>
        <div className={styles.buttons}>
          <Link className="button button--secondary button--lg" to="/docs/getting-started/install">
            Install
          </Link>
        </div>
      </div>
    </header>
  );
};

const Home = (): JSX.Element => {
  const { siteConfig } = useDocusaurusContext();
  return (
    <Layout title={siteConfig.title} description="A minimal 🤏 HTTP-client 🐼 interface 🖥️ for Neovim ❤️.">
      <HomepageHeader />
      <main>
        <Badges />
        <HomepageFeatures />
      </main>
    </Layout>
  );
};

export default Home;
